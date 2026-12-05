extends Control

@export var initial_planet: PlanetData
@export var random_on_start: bool = true
@export var debug_seed: int = 12345

@onready var planet_renderer: ColorRect = $PlanetContainer/PlanetRenderer
@onready var poi_layer: Node2D = $POILayer

var current_data:      PlanetData
var _local_system:     Array[PlanetData] = []   # planet + all its moons, flat
var _system_solar:     SolarData                # to restore when going back
var _system_dock:      Control = null
var _details_panel:    Control = null
var _orbitron:         Font
var _ring_back:    Node2D = null
var _ring_front:   Node2D = null
var _ring_angle:   float  = 0.0
var _ring_particles: Array[Dictionary] = []
var _light_angle:  float  = 0.8
const LIGHT_SPEED: float = 0.04   # radians per second
## Tracks which district POI is currently shown in the district panel.
## Used by _on_building_constructed to refresh panel without DOM traversal.
var _active_district_poi: POIData = null
var _inner_tab_active: String = "SURFACE"  # "SURFACE" or "ORBITAL"
var _panel_scroll_pos: int = 0             # preserved across refreshes
## District / City panel body scroll — kept while the same district refreshes.
var _district_body_scroll: ScrollContainer = null
var _district_scroll_label: String = ""
var _overview_energy_val: Label = null   # kept for live energy updates
var _orbital_layer: OrbitalLayer = null
var _mission_builder_overlay: Control = null  # non-null while Mission Builder is open

## Active rocket launch animation state. Empty when no launch in progress.
## Keys: rocket(Control), radius(float), angle_rel(float), alpha(float),
##       phase(int 0=rise/1=turn/2=fade), phase_t(float), on_complete(Callable),
##       planet_seed(int), orbit_inc(float), insert_angle_rel(float), planet_r(float)
var _rocket_anims: Array[Dictionary] = []
## Station deploy particle anims: {ship, ctrl, t, duration}
var _deploy_anims: Array[Dictionary] = []
var _ship_panel: PanelContainer = null
var _radial_menu: Control = null
## Maps building pm_key -> bool indicating if its mineral switcher tray is expanded
var _open_mineral_switchers: Dictionary = {}

# ── Tutorial highlight state ──────────────────────────────────────────────────
var _tut_highlight:      String  = ""     # current highlight target id
var _tut_highlight_node: Control = null   # specific UI node being pulsed
var _tut_node_tween:     Tween   = null
var _tut_panel_node:     Control = null   # right-panel card secondary pulse
var _tut_panel_tween:    Tween   = null
var _poi_overview_cards: Dictionary = {}  # poi.label -> PanelContainer card

# ── Zoom / pan ────────────────────────────────────────────────────────────────
# Zooming scales the shader's planet radius; the pixel grid keeps its on-screen
# size, so zooming in resolves more terrain detail. Horizontal drag spins the
# globe, vertical drag tilts it (PlanetRenderer), so any latitude can be centred.
const ZOOM_MIN:  float = 1.0
## Zoomed out past the planet (Local System unlocked): neighbouring bodies show
## in the top-right corner (CompanionBodies) and can be clicked to switch to.
const ZOOM_SYSTEM: float = 0.62
const ZOOM_MAX:  float = 5.0    # last step (4x → 5x) is the "city view": markers fade out
const ZOOM_STEP: float = 1.25
## On-screen planet size at 1x zoom, relative to the type-based size.
const PLANET_VIEW_SCALE: float = 0.75
## Ring size relative to the planet radius (matches the original look).
const RING_SCALE: float = 1.4
## Surface district count is uncapped for now (planet level no longer limits it).
const UNLIMITED_SURFACE_DISTRICTS: bool = true
## Per-building level upgrades ("^" button). Off: buildings only have a count.
const BUILDING_LEVELS_ENABLED: bool = false
const RING_VIEW_ANGLE: float = 0.263   # asin(0.26) — the original fixed ring ellipse
var _zoom:        float   = 1.0
var _zoom_target: float   = 1.0
var _zoom_anchor: Vector2 = Vector2.INF   # global point kept under the cursor while zooming
## Double-click on a city → focus it: last click's time (ms) and district label
var _last_click_ms: int = 0
var _last_click_label: String = ""
## Zoom a double-clicked City opens at: district icons fully shown, below the
## closest "city view" where markers fade out.
const CITY_FOCUS_ZOOM: float = 2.6
## Empty-map click: one step up the hierarchy — District → City → Planet.
func _go_up_one_level() -> void:
	if _active_district_poi != null and _active_district_poi in current_data.custom_pois \
			and _active_district_poi.is_orbital():
		_build_orbit_panel(current_data)
		return
	if _active_district_poi != null and _active_district_poi in current_data.custom_pois \
			and not _active_district_poi.is_orbital():
		var city := _city_of(_active_district_poi)
		if city != null:
			_build_city_panel(city, current_data)
			return
	_city_panel_poi = null
	_build_planet_overview(current_data)   # (shows the City while the planet view is locked)

## City panel being shown (the City as a whole), or null.
var _city_panel_poi: POIData = null
## The Orbit panel is showing (see _build_orbit_panel).
var _orbit_panel_open: bool = false
const CompanionScript := preload("res://scripts/planetary/CompanionBodies.gd")
var _companions: Control = null          # CompanionBodies
var _companion_parent: PlanetData = null # the planet, when viewing one of its moons
var _switching_body: bool = false
## Territories grow in from 0 after a body switch (district_reveal uniform).
var _district_reveal: float = 1.0
var _reveal_tween: Tween = null
var _reveal_ghost: Control = null
## Ships flying between this body and a neighbour, drawn on _transit_canvas.
var _transits: Array[ShipData] = []
var _transit_canvas: Control = null
## body -> its stand-in while a switch animation runs (flights follow them).
var _switch_ghosts: Dictionary = {}
const DescentScript := preload("res://scripts/planetary/DescentFX.gd")
const POILayerScript := preload("res://scripts/planetary/POILayer.gd")   # its marker colours
## The colony lander is on its way down (OrbitalLayer DescentFX).
var _lander_descending: bool = false
## The first City must be founded (placement can't be cancelled meanwhile).
var _mandatory_city: bool = false
## Picking the Moon landing site (Found First Settlement) — see _begin_lunar_landing.
var _lunar_landing: bool = false
## "Name your city" box is open — planet clicks are ignored.
var _naming_open: bool = false
const DOUBLE_CLICK_MS: int = 350
var _base_radius:      float = 0.42

# ── Side panel slide ──────────────────────────────────────────────────────────
# The right panel can slide off-screen; the planet view (and the HUD energy
# readout) widen with it so the globe stays centred in whatever space is left.
const PANEL_FRACTION:  float = LeftPanel.WIDTH   # panel width as a fraction of the screen
const PANEL_SLIDE_SEC: float = 0.9   # slow, cinematic: LeftPanel scrambles + VHS-blinks over it
var _panel_open:       bool    = true
var _panel_t:          float   = 1.0  # 1 = fully open, 0 = fully hidden
var _panel_tween:      Tween   = null
var _panel_toggle_btn: Button  = null

# ── Low-res planet render ─────────────────────────────────────────────────────
# The planet shader is quantised to a pixel-art grid (pixel_count cells tall),
# so running it per screen pixel repeats each cell's work ~100× on a zoomed,
# HiDPI view. Instead the shader renders one fragment per cell into a small
# SubViewport, which a TextureRect scales up with nearest filtering. The
# PlanetRenderer node stays (hidden) for input, geometry and shader parameters —
# its material is shared with the low-res canvas.
var _planet_vp:   SubViewport = null
var _planet_px:   ColorRect   = null
var _planet_view: TextureRect = null

# ── Resource lenses & roads ───────────────────────────────────────────────────
## Role overlay shown by the role buttons ("" = none) — FeatureMap.ROLES keys.
var _role: String = ""
var _lens_bar: Control = null
var _lens_buttons: Dictionary = {}      # role -> Button (in the lens menu)
var _lens_main: Button = null            # the one lens button: opens the menu
var _lens_top: HBoxContainer = null      # its row: the orbit toggle, then LENS
var _lens_menu: PanelContainer = null    # the lenses, above the button
var _lens_menu_open := false
var _lens_menu_tw: Tween = null
var _roads_dirty: bool = false
var _maps_ready_seed: int = -1          # planet whose terrain / resource / road maps are built
var _route_cache: Dictionary = {}       # "lonA,latA|lonB,latB" -> route

# ── Manual district placement ─────────────────────────────────────────────────
var _placing_def: DistrictDef = null   # non-null while the player picks a site
var _placing_parent: POIData   = null   # City the new district is built under (null = founding a City)
var _moving_poi: POIData       = null   # settlement being moved (placement mode commits a move)
## The placement hint's message id in the objectives card (NewsFeed.show_message).
const PLACE_MSG := "planet_place"
## VAM snapshot that muffles the music while a site is being picked (edit it in the VAM tab).
## The Esc menu holds the same snapshot; each side holds it under its own name.
const PLACE_SNAPSHOT := &"snapshots/lowpass"

func _make_system(root: PlanetData) -> Array[PlanetData]:
	var arr: Array[PlanetData] = [root]
	for m in root.moons:
		arr.append(m)
	return arr


func _ready() -> void:
	# a new game opens here straight from the main menu (which hid the HUD),
	# not through the galaxy view — so this view turns them on itself
	HUDManager.set_game_hud(not GameState.showcase_mode)
	if not GameState.showcase_mode:
		TutorialManager.start()   # no-op once running
	CursorManager.set_state(CursorManager.State.NORMAL)
	mouse_filter = Control.MOUSE_FILTER_PASS
	if has_node("Background"):
		get_node("Background").mouse_filter = Control.MOUSE_FILTER_IGNORE
		Starfield.apply(get_node("Background") as ColorRect)
	if planet_renderer:
		planet_renderer.mouse_filter = Control.MOUSE_FILTER_PASS
		if planet_renderer.get_parent() is Control:
			(planet_renderer.get_parent() as Control).mouse_filter = Control.MOUSE_FILTER_PASS
	_orbitron = load("res://theme/fonts/Tomorrow/Tomorrow-Regular.ttf")
	planet_renderer.planet_clicked.connect(_on_planet_clicked)
	_setup_lowres_planet()
	ShipManager.ship_arrived.connect(_on_ship_arrived_here)
	ProductionManager.city_leveled.connect(_on_city_leveled)
	ProductionManager.building_constructed.connect(_on_building_constructed_sfx)
	ProductionManager.building_progress_changed.connect(_on_district_progress_sfx)
	ProductionManager.upgrade_finished.connect(_on_upgrade_finished_sfx)
	ProductionManager.planet_leveled.connect(func(seed_val: int, _lv: int) -> void:
		if current_data != null and current_data.seed == seed_val:
			_planet_pulse(Color(1.0, 0.85, 0.5)))
	tree_exiting.connect(func() -> void: AudioManager.set_activity(false, false))
	_build_panel_toggle()
	tree_exiting.connect(func() -> void: HUDManager.set_view_area_fraction(1.0 - _panel_edge_frac(1.0)))
	tree_exiting.connect(func() -> void: NewsFeed.clear_message(PLACE_MSG))   # placement ends with the view
	tree_exiting.connect(func() -> void: VAM.stop_snapshot(PLACE_SNAPSHOT, &"placement"))
	tree_exiting.connect(func() -> void: TooltipManager.set_world_point(null))
	poi_layer.territory_lookup = _territory_at_screen
	poi_layer.excavation_hover_allowed = _can_hover_excavation
	SettingsManager.night_shadow_changed.connect(func(v: float) -> void:
		if planet_renderer.material:
			(planet_renderer.material as ShaderMaterial).set_shader_parameter("night_shadow", v))
	poi_layer.poi_clicked.connect(_on_district_clicked)
	poi_layer.capital_clicked.connect(_on_capital_clicked)
	poi_layer.excavation_clicked.connect(_on_excavation_clicked)
	GameState.excavations_changed.connect(_refresh_excavation_sites)
	GameState.tag_offers_changed.connect(func() -> void:
		if current_data != null:
			_set_planet_hero(current_data)
			_refresh_active_panel())
	get_tree().root.size_changed.connect(_on_resize)
	# back button removed — navigation handled via system dock / unlock flow
	GameState.unlock_changed.connect(_on_unlock_changed)
	GameState.expedition_changed.connect(_on_expedition_changed)
	if GameState.has_meta("focus_news"):   # came here from a news item (NewsFeed.go_to)
		var fn: Dictionary = GameState.get_meta("focus_news")
		GameState.remove_meta("focus_news")
		(func() -> void: focus_news_location(fn)).call_deferred()
	if GameState.has_meta("focus_lander"):   # came here from the HUD's lander notice
		var fl_seed := int(GameState.get_meta("focus_lander"))
		GameState.remove_meta("focus_lander")
		(func() -> void: focus_lander_at(fl_seed)).call_deferred()
	GameState.planet_progress_changed.connect(func(seed_val: int) -> void:
		_build_system_panel()
		if current_data != null and seed_val == current_data.seed:
			_update_panel(current_data)
			_refresh_pois(current_data)
			_build_details_panel(current_data)
			_refresh_active_panel()
			_maybe_choose_starter_advisor.call_deferred())
	_refresh_solar_btn()
	_register_mission_tasks()
	_register_context_commands()
	GameState.minerals_discovered.connect(_on_minerals_discovered)
	TutorialManager.highlight_changed.connect(_on_tutorial_highlight)
	TutorialManager.highlight_cleared.connect(_on_tutorial_highlight_clear)
	if ColonyTutorial.is_simulation():
		_install_course_shade()
	get_node("/root/SkillTree").skill_unlocked.connect(func(_id: String) -> void:
		_lens_tip_cell = ""
		if _id == "civilization_studies" and is_instance_valid(HUDManager.credits_panel):
			HUDManager.credits_panel.refresh_course_hud()
		if ColonyTutorial.is_simulation() and SkillTreeView.is_open:
			return
		_refresh_lens()
		for k: String in _bar_meta:
			_refresh_bar_label_status(k)
		_refresh_district_energy_lbl()
		if current_data != null:
			_update_panel(current_data)
			if _active_district_poi == null:
				_refresh_active_panel()
			else:
				_build_district_panel(_active_district_poi, current_data))

	# load from transition if navigating from SolarView or first launch
	var planet_to_load: PlanetData = SceneTransition.pending_data as PlanetData
	if planet_to_load != null:
		SceneTransition.pending_data = null
		if planet_to_load.moons.is_empty():
			planet_to_load.generate_moons(planet_to_load.seed)
		_system_solar = planet_to_load.get_meta("__solar_data") as SolarData \
			if planet_to_load.has_meta("__solar_data") \
			else GameState.get_home_solar()
		_local_system = _make_system(planet_to_load)
	elif initial_planet != null:
		# inspector-assigned planet (editor testing)
		if initial_planet.moons.is_empty():
			initial_planet.generate_moons(initial_planet.seed)
		planet_to_load = initial_planet
		_local_system = _make_system(planet_to_load)
	else:
		# game start — always load home planet from GameState (Terran, persistent seed)
		planet_to_load = GameState.get_home_planet()
		_local_system  = _make_system(planet_to_load)
	# restore light angle, advancing it by however much real time passed while away
	var now := Time.get_unix_time_from_system() as int
	if GameState.light_last_unix > 0:
		var elapsed := float(now - GameState.light_last_unix)
		GameState.light_angle = fposmod(GameState.light_angle + elapsed * LIGHT_SPEED, TAU)
	_light_angle = GameState.light_angle
	GameState.light_last_unix = now

	load_planet(planet_to_load)
	if _awaiting_capital(current_data):
		_hold_ui()   # before the first frame: the fade-in shows the planet alone
		if ColonyTutorial.is_simulation() and ColonyTutorial.step() in ["turn", "zoom"]:
			_tuck_panel(true)
			_apply_panel_t(0.0)
	if GameState.showcase_mode:
		_enter_showcase_layout()
	# back/forward may have asked for a specific panel of this planet
	var nav_sub: Dictionary = NavigationManager.pending_sub
	if not nav_sub.is_empty():
		_apply_nav_sub(nav_sub)
	NavigationManager.end_apply()
	_nav_visit_current()

# ── Navigation history (NavigationManager) ───────────────────────────────────

## Restores a history entry in place when it is this planet (else the scene reloads).
func nav_apply(entry: Dictionary) -> bool:
	var pd := entry.get("data") as PlanetData
	if current_data == null or pd == null or pd.seed != current_data.seed:
		return false
	_apply_nav_sub(entry.get("sub", {}))
	return true

## Opens the panel a history entry points at: overview, a City, a district or the Orbit.
func _apply_nav_sub(sub: Dictionary) -> void:
	if current_data == null:
		return
	var key := "city" if sub.has("city") else ("district" if sub.has("district") else "")
	var target: POIData = null
	if key != "":
		for p: POIData in current_data.custom_pois:
			if p.label == String(sub[key]):
				target = p
				break
	if sub.has("orbit") and GameState.get_planet(current_data.seed).orbit_level > 0:
		_build_orbit_panel(current_data)
	elif key == "city" and target != null:
		_build_city_panel(target, current_data)
	elif key == "district" and target != null:
		_build_district_panel(target, current_data)
		if not target.is_orbital():
			_select_district_on_planet(target.label)
	else:   # overview, or the City/district no longer exists
		_active_district_poi = null
		_city_panel_poi = null
		poi_layer.deselect_all()
		_build_planet_overview(current_data)
	_reveal_panel()

# ── Right-click actions (CommandRegistry + ContextMenu) ──────────────────────

## The City / district / station under the cursor, or null.
func _poi_at_screen(global_pos: Vector2) -> POIData:
	if current_data == null:
		return null
	var idx := _territory_at_screen(global_pos)
	if idx < 0:
		idx = poi_layer._hovered_index
	if idx < 0 or idx >= poi_layer._pois.size():
		return null
	return _find_poi(current_data, String(poi_layer._pois[idx].get("label", "")))

## Right-click: the actions for what's under the cursor (a POI, else the surface).
func _open_context_menu(global_pos: Vector2) -> void:
	if current_data == null or _is_placing_site() or _naming_open or GameState.showcase_mode:
		return
	if not _is_over_planet_area(global_pos):   # e.g. over the side panel
		return
	var poi := _poi_at_screen(global_pos)
	if poi != null:
		_open_context_menu_for_poi(poi, global_pos)
		return
	var target: Variant = {"pos": global_pos, "hit": _screen_to_lonlat(global_pos)}
	var title := current_data.planet_name
	var subtitle := "Surface" if bool(target["hit"]["hit"]) else "Space"
	var cmds := CommandRegistry.commands_for("surface", target)
	if cmds.is_empty():
		return
	AudioManager.play("click")
	ContextMenu.open(self, title, subtitle, cmds, global_pos)

## Opens the context menu for a specific POI by label (or active panel POI if label is empty).
func open_poi_context_menu(poi_label: String, global_pos: Vector2) -> bool:
	if current_data == null or _is_placing_site() or _naming_open or GameState.showcase_mode:
		return false
	var poi := _find_poi(current_data, poi_label)
	if poi == null:
		poi = _active_district_poi if _active_district_poi != null else _city_panel_poi
	if poi == null:
		return false
	return _open_context_menu_for_poi(poi, global_pos)

func _open_context_menu_for_poi(poi: POIData, global_pos: Vector2) -> bool:
	if ColonyTutorial.is_simulation():
		return false
	if current_data == null or poi == null:
		return false
	var kind := ""
	var title := poi.shown_name()
	var subtitle := ""
	var pp := GameState.get_planet(current_data.seed)
	if poi.is_orbital():
		kind = "station"
		var odef := ProductionManager.district_def(poi)
		subtitle = "Orbit City" if Leveling.is_orbit_city(current_data, poi) \
			else (odef.display_name if odef != null else "Orbit district")
	elif poi.is_city():
		kind = "city"
		subtitle = "City  //  Lv %d" % Leveling.city_level(pp, poi)
	else:
		kind = "district"
		subtitle = "%s  //  Lv %d" % [poi.type_tag.capitalize(), int(pp.district_levels.get(poi.label, 1))]
	if poi.constructing:
		subtitle += "  //  under construction"
	var cmds := CommandRegistry.commands_for(kind, poi)
	if cmds.is_empty():
		return false
	AudioManager.play("click")
	ContextMenu.open(self, title, subtitle, cmds, global_pos)
	return true

## Why `poi` can't level up now ("" when it can). Shared by the panel button and the menu.
func _district_level_up_block(poi: POIData, planet: PlanetData) -> String:
	if not ColonyTutorial.permits_level(planet, poi, false):
		return "Follow the advisor's current step"
	var pp := GameState.get_planet(planet.seed)
	var lv: int = pp.district_levels.get(poi.label, 1)
	if pp.is_district_upgrading(poi.label):
		return "Already upgrading"
	if lv >= Balance.cfg.max_district_level:
		return "Max level"
	var block := Leveling.district_level_block(planet, pp, poi)
	if block != "":
		return block
	if GameState.credits < Leveling.district_level_credits(lv):
		return "Not enough credits"
	return ""

func _district_level_up(poi: POIData, planet: PlanetData) -> bool:
	var pp := GameState.get_planet(planet.seed)
	var lv: int = pp.district_levels.get(poi.label, 1)
	if _district_level_up_block(poi, planet) != "" or not pp.can_upgrade_district(poi.label) \
			or not GameState.spend_credits(Leveling.district_level_credits(lv)):
		AudioManager.play("error")
		return false
	AudioManager.play("level_up")
	pp.level_paid[poi.label] = float(pp.level_paid.get(poi.label, 0.0)) + Leveling.district_level_credits(lv)
	pp.upgrade_district(poi.label)
	GameState.planet_progress_changed.emit(planet.seed)
	return true

func _city_level_up_block(city: POIData, planet: PlanetData) -> String:
	if not ColonyTutorial.permits_level(planet, city, true):
		return "Follow the advisor's current step"
	var pp := GameState.get_planet(planet.seed)
	var block := Leveling.city_level_block(planet, pp, city)
	if block != "":
		return block
	if GameState.credits < Leveling.city_level_credits(Leveling.city_level(pp, city) + 1):
		return "Not enough credits"
	return ""

func _city_level_up(city: POIData, planet: PlanetData) -> bool:
	var pp := GameState.get_planet(planet.seed)
	var price := Leveling.city_level_credits(Leveling.city_level(pp, city) + 1)
	if _city_level_up_block(city, planet) != "" or not GameState.spend_credits(price):
		AudioManager.play("error")
		return false
	AudioManager.play("level_up")
	var ck := "city:" + city.label
	pp.level_paid[ck] = float(pp.level_paid.get(ck, 0.0)) + price
	pp.city_upgrading[city.label] = 0.0   # ProductionManager finishes it (city_leveled)
	GameState.planet_progress_changed.emit(planet.seed)
	return true

## Why a new district can't be placed in `city` right now ("" when it can).
func _add_district_block(city: POIData, def: DistrictDef) -> String:
	if not ColonyTutorial.permits_district(def.id):
		return "Follow the advisor's current district"
	var pp := GameState.get_planet(current_data.seed)
	if city.constructing:
		return "The City is still under construction"
	if Leveling.city_district_count(current_data, city) >= Leveling.city_max_districts(Leveling.city_level(pp, city), current_data):
		return "City is full: level the City up"
	if def.max_per_planet > 0 and DistrictDef.count_on_planet(def, current_data) >= def.max_per_planet:
		return "Limit reached (%d per planet)" % def.max_per_planet
	if GameState.credits < DistrictDef.placement_cost(def, current_data, city.label):
		return "Not enough credits"
	return ""

func _open_poi_panel(poi: POIData) -> void:
	_reveal_panel()
	if poi.is_orbital():
		_build_orbit_panel(current_data)
	elif poi.is_city():
		_build_city_panel(poi, current_data)
	else:
		_build_district_panel(poi, current_data)
		_select_district_on_planet(poi.label)

## Default actions for things on the planet view. Other systems can add more
## for the same kinds with CommandRegistry.add_provider.
func _register_context_commands() -> void:
	CommandRegistry.add_provider("city", self, _city_commands)
	CommandRegistry.add_provider("district", self, _district_commands)
	CommandRegistry.add_provider("station", self, _station_commands)
	CommandRegistry.add_provider("surface", self, _surface_commands)

const CMD_OPEN_COL  := Color(0.60, 0.75, 1.0)
const CMD_LEVEL_COL := Color(0.55, 1.0, 0.65)
const CMD_BUILD_COL := Color(1.0, 0.85, 0.45)
const CMD_MANAGE_COL := Color(0.80, 0.80, 0.88)
const CMD_DANGER_COL := Color(1.0, 0.55, 0.45)

func _city_commands(city: POIData) -> Array:
	var pp := GameState.get_planet(current_data.seed)
	var lv := Leveling.city_level(pp, city)
	var cap_lv: int = pp.district_levels.get(city.label, 1)
	var out: Array = [
		GameCommand.make("open_city", "Open City", _open_poi_panel.bind(city), Callable(),
			{"icon": "▤", "color": CMD_OPEN_COL}),
		GameCommand.make("open_capital", "Open Capital District", _open_capital.bind(city),
			_under_construction_block.bind(city), {"icon": "■", "color": CMD_OPEN_COL}),
		GameCommand.make("focus_city", "Focus City", _focus_city.bind(city), Callable(),
			{"icon": "◎", "color": CMD_OPEN_COL}),
		GameCommand.make("city_level_up", "Level up City  (Lv %d → %d)" % [lv, lv + 1],
			_city_level_up_and_open.bind(city), _city_level_up_block.bind(city, current_data),
			{"icon": "▲", "color": CMD_LEVEL_COL,
			 "cost": HUDManager.fmt_credits(Leveling.city_level_credits(lv + 1)) + " cr",
			 "tooltip": "Needs %d total district levels in the City." % Leveling.city_level_req(lv + 1)}),
		GameCommand.make("capital_level_up", "Level up Capital District  (Lv %d → %d)" % [cap_lv, cap_lv + 1],
			_district_level_up_and_open.bind(city), _district_menu_block.bind(city),
			{"icon": "△", "color": CMD_LEVEL_COL,
			 "cost": HUDManager.fmt_credits(Leveling.district_level_credits(cap_lv)) + " cr"}),
	]
	for def: DistrictDef in _district_options(current_data, false, city):
		out.append(GameCommand.make("add_district_" + def.type_key(), "Add %s" % def.display_name,
			_begin_district_placement.bind(def, city), _add_district_block.bind(city, def),
			{"icon": def.icon if def.icon != "" else "+", "color": CMD_BUILD_COL,
			 "cost": HUDManager.fmt_credits(DistrictDef.placement_cost(def, current_data, city.label)) + " cr",
			 "tooltip": "Pick a site near %s for the new district." % city.shown_name()}))
	out.append_array(_manage_commands(city))
	return out

func _district_commands(poi: POIData) -> Array:
	var pp := GameState.get_planet(current_data.seed)
	var lv: int = pp.district_levels.get(poi.label, 1)
	var out: Array = [
		GameCommand.make("open_district", "Open District", _open_poi_panel.bind(poi),
			_under_construction_block.bind(poi), {"icon": "▤", "color": CMD_OPEN_COL}),
		GameCommand.make("district_level_up", "Level up  (Lv %d → %d)" % [lv, lv + 1],
			_district_level_up_and_open.bind(poi), _district_menu_block.bind(poi),
			{"icon": "▲", "color": CMD_LEVEL_COL,
			 "cost": HUDManager.fmt_credits(Leveling.district_level_credits(lv)) + " cr"}),
	]
	var city := _city_of(poi)
	if city != null:
		out.append(GameCommand.make("open_parent_city", "Open %s" % city.shown_name(),
			_open_poi_panel.bind(city), Callable(), {"icon": "▣", "color": CMD_OPEN_COL}))
		out.append(GameCommand.make("focus_city", "Focus City", _focus_city.bind(city), Callable(),
			{"icon": "◎", "color": CMD_OPEN_COL}))
	out.append_array(_manage_commands(poi))
	return out

# ── Settlement management (GDD §15, KARARLAR §6) ─────────────────────────────

## Remove buildings, move and demolish for a City or district (Clear / Reset
## were dropped in the 28.10 playtest: demolish one thing at a time instead).
func _manage_commands(poi: POIData) -> Array:
	var out: Array = []
	if GameState.showcase_mode or poi.is_orbital():
		return out
	var pp := GameState.get_planet(current_data.seed)
	var rate := Settlement.refund_rate()
	out.append_array(_cancel_commands(poi, pp))
	for b: Dictionary in pp.buildings_in_district(poi.label):
		if b.get("constructing", false):
			continue
		var def := BuildingDef.find(b.get("building_id", ""))
		if def == null:
			continue
		out.append(GameCommand.make("remove_" + def.building_id, "Remove 1 × %s  (%d left)" % [def.display_name, int(b.get("amount", 1)) - 1],
			_remove_one_building.bind(b), Callable(),
			{"icon": "−", "color": CMD_MANAGE_COL,
			 "cost": "+" + Economy.cost_text(_refund_cost(b)),
			 "tooltip": "Refund %d%% of what this building cost (credits and materials)." % int(round(rate * 100.0))}))
	var what := "City" if poi.is_city() else "district"
	out.append(GameCommand.make("move", "Move %s…" % what, _begin_move.bind(poi),
		Settlement.move_block.bind(current_data, poi),
		{"icon": "✥", "color": CMD_MANAGE_COL,
		 "cost": HUDManager.fmt_credits(Settlement.move_fee(current_data, poi)) + " cr",
		 "tooltip": "Pick a new site. Fee: 10%% of the credits paid for it%s." % (
			" and its districts, which move with it" if poi.is_city() else "")}))
	out.append(GameCommand.make("demolish", "Demolish %s…" % what, _confirm_settlement.bind("demolish", poi),
		Settlement.block.bind("demolish", current_data, poi), {"icon": "✖", "color": CMD_DANGER_COL,
		 "tooltip": "Removes it%s. The planet itself stays." % (" with all its districts" if poi.is_city() else "")}))
	return out

## Demolish as a visible button (the same command as the right-click menu, so
## players find it — playtest 23.10).
## The level-up button with Demolish beside it as a square icon button, like
## the Companions' beside Trade (playtest 31.10).
func _with_demolish(level_btn: Control, poi: POIData) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	level_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(level_btn)
	var b := IconButton.create("", "danger", IconButton.Variant.NEGATIVE)
	var block := Settlement.block("demolish", current_data, poi)
	b.disabled = block != ""
	b.pressed.connect(func() -> void:
		AudioManager.play("click")
		_confirm_settlement("demolish", poi))
	var tip := String(Settlement.preview("demolish", current_data, poi)["text"]) if block == "" else block
	var title := "Demolish " + ("City" if poi.is_city() else "District")
	b.mouse_entered.connect(func() -> void: TooltipManager.show_tip(title, tip + "\n\nRight-click it on the map for every action."))
	b.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	row.add_child(b)
	return row

## "Call off" commands for unfinished work at a City / district: its own
## construction, a level-up in progress, buildings still going up. Full refund.
func _cancel_commands(poi: POIData, pp: PlanetProgress) -> Array:
	var out: Array = []
	if poi.constructing:
		var back := {Economy.CREDITS: maxf(poi.paid_credits, 0.0)}
		back.merge(poi.paid_materials)
		out.append(GameCommand.make("cancel_construction", "Cancel construction", _cancel_district.bind(poi),
			Settlement.cancel_district_block.bind(current_data, poi),
			{"icon": "✖", "color": CMD_DANGER_COL, "cost": "+" + Economy.cost_text(back),
			 "tooltip": "Calls off the construction. Everything paid comes back."}))
	for city_lv: bool in ([true, false] if poi.is_city() else [false]):
		var paid := Settlement.level_in_progress_paid(pp, poi, city_lv)
		if paid > 0.0:
			out.append(GameCommand.make("cancel_level_" + ("city" if city_lv else "district"),
				"Cancel %s level-up" % ("City" if city_lv else ("Capital" if poi.is_city() else "district")),
				_cancel_level.bind(poi, city_lv), Callable(),
				{"icon": "✖", "color": CMD_DANGER_COL, "cost": "+" + HUDManager.fmt_credits(paid * Settlement.refund_rate()) + " cr",
				 "tooltip": "Calls off the level-up. %d%% of its price comes back." % _refund_pct()}))
	for b: Dictionary in pp.buildings_in_district(poi.label):
		var def := BuildingDef.find(b.get("building_id", ""))
		if def == null or not b.get("constructing", false):
			continue
		var bb := {Economy.CREDITS: PlanetProgress.stack_paid(b)}
		bb.merge(PlanetProgress.stack_mats(b))
		out.append(GameCommand.make("cancel_" + String(b.get("uid", "")), "Cancel %s" % def.display_name,
			_cancel_building.bind(b), Callable(),
			{"icon": "✖", "color": CMD_DANGER_COL, "cost": "+" + Economy.cost_text(bb),
			 "tooltip": "Calls off this building. Everything paid comes back."}))
	return out

func _cancel_district(poi: POIData) -> void:
	if ColonyTutorial.active():
		return
	var back := Settlement.cancel_district(current_data, poi)
	if back.is_empty():
		AudioManager.play("error")
		return
	AudioManager.play("click")
	_notify("site_cancelled", {"site": poi.shown_name(), "refund": Economy.cost_text(back)}, poi)
	if _panel_open and (_active_district_poi == poi or _city_panel_poi == poi):
		_set_panel_open(false)
	load_planet(current_data)

static func _refund_pct() -> int:
	return int(round(Settlement.refund_rate() * 100.0))

## Confirms calling off a level-up in progress; `cancel` does it and returns
## what came back, as text.
func _ask_cancel_upgrade(what: String, cancel: Callable) -> void:
	AudioManager.play("click")
	ConfirmPanel.ask(self, "Cancel the %s?" % what,
		"It stops now and %d%% of what it cost comes back (more with the Recycling skills)." % _refund_pct(),
		"CANCEL IT", func() -> void:
			var got: String = cancel.call()
			AudioManager.play("click")
			_notify("upgrade_cancelled", {"upgrade": what, "refund": got})
			_refresh_active_panel())

func _cancel_level(poi: POIData, city_lv: bool) -> void:
	if ColonyTutorial.active():
		return
	var back := Settlement.cancel_level(GameState.get_planet(current_data.seed), poi, city_lv)
	if back <= 0.0:
		AudioManager.play("error")
		return
	AudioManager.play("click")
	_notify("site_level_cancelled", {"site": poi.shown_name(), "refund": Economy.fmt(back)}, poi)
	_refresh_active_panel()

func _cancel_building(entry: Dictionary) -> void:
	if ColonyTutorial.active():
		return
	var back := Settlement.cancel_building(GameState.get_planet(current_data.seed), entry)
	if back.is_empty():
		AudioManager.play("error")
		return
	AudioManager.play("click")
	_notify("building_cancelled", {"refund": Economy.cost_text(back)})
	_refresh_active_panel()

## What removing one building of a stack gives back: { credits, material: amount }.
static func _refund_cost(entry: Dictionary) -> Dictionary:
	var out := {Economy.CREDITS: Settlement.remove_refund(entry, 1)}
	out.merge(Settlement.remove_refund_mats(entry, 1))
	return out

func _remove_one_building(entry: Dictionary) -> void:
	if not ColonyTutorial.permits_remove(entry):
		AudioManager.play("denied")
		return
	var back := _refund_cost(entry)   # before the stack shrinks
	Settlement.remove_buildings(GameState.get_planet(current_data.seed), entry, 1)
	ColonyTutorial.note("remove_house")
	AudioManager.play("click")
	_notify("building_removed", {"refund": Economy.cost_text(back)})
	_refresh_active_panel()

func _confirm_settlement(kind: String, poi: POIData) -> void:
	if ColonyTutorial.active():
		return
	var pv := Settlement.preview(kind, current_data, poi)
	var verb: String = {"clear": "Clear", "reset": "Reset", "demolish": "Demolish"}[kind]
	var data := current_data
	ConfirmPanel.ask(self, "%s %s?" % [verb, poi.shown_name()], String(pv["text"]), verb.to_upper(),
		func() -> void:
			if Settlement.block(kind, data, poi) != "":
				AudioManager.play("error")
				return
			var refund := 0.0
			match kind:
				"clear":    refund = Settlement.clear(data, poi)
				"reset":    refund = Settlement.reset(data, poi)
				"demolish": refund = Settlement.demolish(data, poi)
			AudioManager.play("click")
			var back := {Economy.CREDITS: refund}
			back.merge(pv.get("materials", {}))   # materials go back with the credits
			_notify("site_work_finished", {"action": verb, "site": poi.shown_name(), "refund": Economy.cost_text(back)})
			if kind == "demolish" and _panel_open:
				_set_panel_open(false)
			load_planet(data))

func _try_move_here(site: Vector2) -> void:
	var poi := _moving_poi
	var block := Settlement.move_site_block(current_data, poi, site)
	if block == "" and not poi.is_city() and not _placement_system_check(_placing_def, site.x, site.y)["ok"]:
		block = "Too far from its City"
	if block == "":
		block = Settlement.move_block(current_data, poi)
	if block != "":
		AudioManager.play("error")
		_show_unlock_toast("Can't move here", block)
		return
	var fee := Settlement.move_fee(current_data, poi)
	if not Settlement.move(current_data, poi, site):
		AudioManager.play("error")
		return
	AudioManager.play("construct")
	_end_district_placement()
	_notify("site_move_finished", {"site": poi.shown_name(), "cost": Economy.fmt(fee)}, poi)
	load_planet(current_data)

## Starts placement mode for moving a settlement (its whole subtree follows).
func _begin_move(poi: POIData) -> void:
	if ColonyTutorial.active():
		return
	var def := ProductionManager.district_def(poi)
	if def == null:
		return
	_begin_district_placement(def, null if poi.is_city() else _city_of(poi))
	_moving_poi = poi
	_show_unlock_toast("Move %s" % poi.shown_name(),
		"Click the new site. Fee %s credits." % Economy.fmt(Settlement.move_fee(current_data, poi)))

func _station_commands(poi: POIData) -> Array:
	return [GameCommand.make("open_orbit", "Open Orbit", _open_poi_panel.bind(poi), Callable(),
		{"icon": "⊙", "color": CMD_OPEN_COL})]

func _surface_commands(t: Dictionary) -> Array:
	var out: Array = []
	var city_def := DistrictDef.find(DistrictDef.Type.CITY)
	if city_def != null:
		out.append(GameCommand.make("found_city_here", "Found City here",
			_found_city_at.bind(city_def, t["pos"]), _found_city_here_block.bind(bool(t["hit"]["hit"])),
			{"icon": "✚", "color": CMD_BUILD_COL,
			 "cost": HUDManager.fmt_credits(DistrictDef.placement_cost(city_def, current_data)) + " cr",
			 "tooltip": "Starts City placement at this spot. If it can't be built exactly here, placement stays open so you can pick another site."}))
	out.append(GameCommand.make("planet_overview", "Planet overview", _show_planet_overview, Callable(),
		{"icon": "▤", "color": CMD_OPEN_COL}))
	out.append(GameCommand.make("star_system", "Star system view", _go_back, _star_system_block,
		{"icon": "☉", "color": CMD_OPEN_COL}))
	return out

# small targets for the commands above (bound with .bind)
func _under_construction_block(poi: POIData) -> String:
	return "Under construction" if poi.constructing else ""

func _district_menu_block(poi: POIData) -> String:
	return "Under construction" if poi.constructing else _district_level_up_block(poi, current_data)

func _open_capital(city: POIData) -> void:
	_reveal_panel()
	_build_district_panel(city, current_data)
	_select_district_on_planet(city.label)

func _city_level_up_and_open(city: POIData) -> void:
	if _city_level_up(city, current_data):
		_open_poi_panel(city)

func _district_level_up_and_open(poi: POIData) -> void:
	if _district_level_up(poi, current_data):
		_open_poi_panel(poi)

func _found_city_here_block(on_ground: bool) -> String:
	if not on_ground:
		return "Point at the planet's surface"
	if not GameState.get_planet(current_data.seed).is_colonized:
		return "This world isn't colonized"
	return _found_city_block(current_data)

func _found_city_at(city_def: DistrictDef, pos: Vector2) -> void:
	_begin_district_placement(city_def, null)
	_try_place_district(pos)

func _show_planet_overview() -> void:
	_reveal_panel()
	_apply_nav_sub({})

func _star_system_block() -> String:
	return "" if GameState.can_view_solar() else "Star system not unlocked yet"

var _panel_menu_key := ""   # the menu the side panel last showed (CyberReveal on change)

func _nav_visit(planet: PlanetData, sub: Dictionary, label: String) -> void:
	if planet != null:
		var entry := NavigationManager.planet_entry(planet, sub, label)
		if entry["key"] != _panel_menu_key:   # a new menu, not the same one rebuilt
			_panel_menu_key = entry["key"]
			($SidePanel as LeftPanel).reveal()
		NavigationManager.visit(entry)

## Records whichever panel is showing (same precedence as _refresh_active_panel).
func _nav_visit_current() -> void:
	if current_data == null:
		return
	if _city_panel_poi != null and _city_panel_poi in current_data.custom_pois:
		_nav_visit(current_data, {"city": _city_panel_poi.label}, _city_panel_poi.display_name)
	elif _orbit_panel_open:
		_nav_visit(current_data, {"orbit": true}, "Orbit")
	elif _active_district_poi != null and _active_district_poi in current_data.custom_pois:
		_nav_visit(current_data, {"district": _active_district_poi.label}, _active_district_poi.display_name)
	else:
		_nav_visit(current_data, {}, "")

## Showcase (read-only viewer): no side panel or tab, the globe fills the screen.
func _enter_showcase_layout() -> void:
	_panel_open = false
	_apply_panel_t(0.0)
	($SidePanel as Control).visible = false
	if _panel_toggle_btn != null:
		_panel_toggle_btn.visible = false

func _save_light_angle() -> void:
	GameState.light_angle     = _light_angle
	GameState.light_last_unix = Time.get_unix_time_from_system() as int

# ── Tutorial highlight helpers ───────────────────────────────────────────────

func _on_tutorial_highlight(target_id: String) -> void:
	_tut_highlight = target_id
	if target_id == "construction_wait":
		if is_instance_valid(_tut_highlight_node):
			_tut_highlight_node.modulate = Color.WHITE
		if _tut_node_tween != null and _tut_node_tween.is_valid():
			_tut_node_tween.kill()
		_tut_highlight_node = null
		_stop_tut_panel_pulse()
		TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))

func _on_tutorial_highlight_clear() -> void:
	_tut_highlight = ""
	if is_instance_valid(_tut_highlight_node):
		_tut_highlight_node.modulate = Color.WHITE
	if _tut_node_tween != null and _tut_node_tween.is_valid():
		_tut_node_tween.kill()
	_tut_highlight_node = null
	_stop_tut_panel_pulse()
	TutorialManager.set_allowed_rects([])
	TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))

func _start_tut_node_pulse(node: Control) -> void:
	if _tut_node_tween != null and _tut_node_tween.is_valid():
		_tut_node_tween.kill()
	if is_instance_valid(_tut_highlight_node) and _tut_highlight_node != node:
		_tut_highlight_node.modulate = Color.WHITE
	if not is_instance_valid(node):
		return
	if ColonyTutorial.is_simulation():
		_tut_highlight_node = node
	node.modulate = Color.WHITE
	_tut_node_tween = get_tree().create_tween().bind_node(node).set_loops()
	_tut_node_tween.tween_property(node, "modulate", Color(2.2, 2.0, 1.6, 1.0), 0.50)
	_tut_node_tween.tween_property(node, "modulate", Color(1.0, 1.0, 1.0, 1.0), 0.50)

func _start_tut_panel_pulse(node: Control) -> void:
	_stop_tut_panel_pulse()
	if not is_instance_valid(node):
		return
	_tut_panel_node = node
	node.modulate = Color.WHITE
	_tut_panel_tween = get_tree().create_tween().bind_node(node).set_loops()
	_tut_panel_tween.tween_property(node, "modulate", Color(2.2, 2.0, 1.6, 1.0), 0.50)
	_tut_panel_tween.tween_property(node, "modulate", Color(1.0, 1.0, 1.0, 1.0), 0.50)

func _stop_tut_panel_pulse() -> void:
	if _tut_panel_tween != null and _tut_panel_tween.is_valid():
		_tut_panel_tween.kill()
	if is_instance_valid(_tut_panel_node):
		_tut_panel_node.modulate = Color.WHITE
	_tut_panel_node = null
	_tut_panel_tween = null

func _notify_tutorial_district_opened(poi: POIData, root: VBoxContainer) -> void:
	if TutorialManager.is_waiting_construction():
		return
	var target_bid := TutorialManager.get_action_building_target()
	if target_bid == "":
		return
	var buildable := BuildingDef.for_poi_and_planet(poi.build_poi_type(), current_data.planet_type, poi.is_orbital(), false, current_data.seed)
	var can_here := false
	for def in buildable:
		if def.building_id == target_bid:
			can_here = true
			break
	if not can_here:
		return
	# the slot cards sit inside the panel's scrolling body, not directly under root
	var card := _find_slot_card(root)
	if card != null:
		_tut_highlight_node = card
		_start_tut_node_pulse(_tut_highlight_node)

## First empty-slot card anywhere under `node` (null if none).
func _find_slot_card(node: Node) -> Control:
	for child in node.get_children():
		if child is PanelContainer and child.has_meta("is_slot_card"):
			return child as Control
		var deeper := _find_slot_card(child)
		if deeper != null:
			return deeper
	return null

func _notify_tutorial_planet_level_up_btn(btn: Button) -> void:
	if TutorialManager.get_action_step_type() != "planet_level_up": return
	_tut_highlight_node = btn
	_start_tut_node_pulse(btn)

func _notify_tutorial_district_upgrade_btn(btn: Button) -> void:
	if TutorialManager.get_action_step_type() != "district_upgrade": return
	_tut_highlight_node = btn
	_start_tut_node_pulse(btn)

func _notify_tutorial_district_type_dropdown(dd: PanelContainer) -> void:
	if TutorialManager.is_waiting_construction():
		return
	if TutorialManager.get_action_step_type() != "district":
		return
	var target_id: int = TutorialManager.get_action_district_target()
	if target_id < 0:
		return
	var vbox := dd.get_child(0) as VBoxContainer
	if vbox == null:
		return
	for child in vbox.get_children():
		if child is Button and child.has_meta("district_def_id"):
			if int(child.get_meta("district_def_id")) == target_id:
				_tut_highlight_node = child as Control
				_start_tut_node_pulse(_tut_highlight_node)
				return

## Screen position for the tutorial ring on a POI; off-screen while that side of
## the globe faces away (or the POI isn't drawn).
func _tut_ring_on(label: String) -> Vector2:
	for poi: Dictionary in poi_layer._pois:
		if poi["label"] == label:
			return poi["screen"] if poi["visible"] else Vector2(-999.0, -999.0)
	return Vector2(-999.0, -999.0)

## The district the current guided step placed (its first target's type; newest wins).
func _tutorial_step_district() -> POIData:
	if current_data == null or TutorialManager._guided_step >= TutorialManager.GUIDED_STEPS.size():
		return null
	var step: Dictionary = TutorialManager.GUIDED_STEPS[TutorialManager._guided_step]
	if step["type"] != "action":
		return null
	var t0: Dictionary = step["targets"][0]
	if t0["type"] != "district":
		return null
	var ddef := DistrictDef.find(int(t0["id"]) as DistrictDef.Type)
	if ddef == null:
		return null
	var found: POIData = null
	for p: POIData in current_data.custom_pois:
		if int(p.poi_type) == int(ddef.to_poi_type()):
			found = p
	return found

func _update_tutorial_highlight() -> void:
	if not TutorialManager._action_block_on:
		return
	var allowed: Array[Rect2] = []
	var vp := get_viewport().get_visible_rect()
	var px := _panel_right_edge()
	var planet_area := Rect2(px, 0.0, vp.size.x - px, vp.size.y)
	# Construction wait
	if TutorialManager.is_waiting_construction():
		TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))
		_stop_tut_panel_pulse()
		for card_v in _poi_overview_cards.values():
			if card_v != null and is_instance_valid(card_v):
				allowed.append((card_v as Control).get_global_rect())
		allowed.append(planet_area)
		TutorialManager.set_allowed_rects(allowed)
		return
	if _tut_highlight == "":
		return
	# Specific dropdown row
	if is_instance_valid(_tut_highlight_node) and (
			_tut_highlight_node.has_meta("building_id") or
			_tut_highlight_node.has_meta("district_def_id")):
		TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))
		allowed.append(_tut_highlight_node.get_global_rect())
		TutorialManager.set_allowed_rects(allowed)
		return
	# Slot card / ADD DISTRICT button
	if is_instance_valid(_tut_highlight_node):
		TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))
		var parent := _tut_highlight_node.get_parent()
		if parent != null:
			for sib in parent.get_children():
				if sib is Control and sib.has_meta("is_slot_card"):
					allowed.append((sib as Control).get_global_rect())
		if allowed.is_empty():
			allowed.append(_tut_highlight_node.get_global_rect())
		allowed.append(planet_area)
		TutorialManager.set_allowed_rects(allowed)
		return
	# POI ring modes
	var ring_pos := Vector2(-999.0, -999.0)
	var panel_lbl := ""
	match _tut_highlight:
		"capital":
			var cap_key := TutorialManager._first_city_key(current_data) if current_data != null else ""
			if cap_key != "":
				ring_pos = poi_layer.get_poi_screen_pos(cap_key)
			panel_lbl = cap_key
			if ring_pos.x > -900.0:
				allowed.append(Rect2(ring_pos - Vector2(90, 90), Vector2(180, 180)))
			var cap_card_v = _poi_overview_cards.get(cap_key, null)
			if cap_card_v != null and is_instance_valid(cap_card_v):
				allowed.append((cap_card_v as Control).get_global_rect())
		"generator_district":
			if _active_district_poi != null:
				# the district panel is open: its slot card pulses, no ring on the globe
				allowed.append(planet_area)
			else:
				# the district this step just placed (newest of the step's type)
				var target := _tutorial_step_district()
				if target != null:
					ring_pos = _tut_ring_on(target.label)
					var cv = _poi_overview_cards.get(target.label, null)
					if cv != null and is_instance_valid(cv):
						allowed.append((cv as Control).get_global_rect())
				if ring_pos.x > -900.0:
					allowed.append(Rect2(ring_pos - Vector2(90, 90), Vector2(180, 180)))
		"planet_level_up_btn":
			if is_instance_valid(_tut_highlight_node):
				allowed.append(_tut_highlight_node.get_global_rect())
			allowed.append(planet_area)
		"district_upgrade_btn", "city_level_up_btn":
			if is_instance_valid(_tut_highlight_node):
				allowed.append(_tut_highlight_node.get_global_rect())
			allowed.append(planet_area)
		"add_district":
			# point at the City the district goes into — its ring is where it can stand
			var city_key := _placing_parent.label if _placing_parent != null \
				else (TutorialManager._first_city_key(current_data) if current_data != null else "")
			if city_key != "":
				ring_pos = _tut_ring_on(city_key)
			if is_instance_valid(_tut_highlight_node):
				allowed.append(_tut_highlight_node.get_global_rect())
			elif ring_pos.x > -900.0:
				allowed.append(Rect2(ring_pos - Vector2(90, 90), Vector2(180, 180)))
		"construction_wait":
			TutorialManager.set_highlight_pos(Vector2(-999.0, -999.0))
			if _active_district_poi != null:
				var cv = _poi_overview_cards.get(_active_district_poi.label, null)
				if cv != null and is_instance_valid(cv):
					allowed.append((cv as Control).get_global_rect())
			allowed.append(planet_area)
			TutorialManager.set_allowed_rects(allowed)
			return
	# Always allow planet drag and all district overview cards
	allowed.append(planet_area)
	for card_v in _poi_overview_cards.values():
		if card_v != null and is_instance_valid(card_v):
			allowed.append((card_v as Control).get_global_rect())
	TutorialManager.set_highlight_pos(ring_pos)
	TutorialManager.set_allowed_rects(allowed)
	# Panel card pulse
	var want_card_v = _poi_overview_cards.get(panel_lbl, null)
	var want_card: Control = (want_card_v as Control) if (want_card_v != null and is_instance_valid(want_card_v)) else null
	if want_card != _tut_panel_node:
		if want_card == null:
			_stop_tut_panel_pulse()
		else:
			_start_tut_panel_pulse(want_card)

# ─────────────────────────────────────────────────────────────────────────────

## Leaves the planet view for the star system (the Local System view is gone —
## a body's moons show in the corner when zoomed out). Needs the system unlocked.
func _go_back() -> void:
	if ColonyTutorial.is_simulation() or not GameState.can_view_solar():
		return
	AudioManager.set_activity(false, false)
	_save_light_angle()
	var sd := _system_solar if _system_solar != null else GameState.get_home_solar()
	SceneTransition.go("res://scenes/solar/SolarView.tscn", sd)

## A district or building of `data` is under construction.
func _is_constructing(data: PlanetData) -> bool:
	for p: POIData in data.custom_pois:
		if p.constructing:
			return true
	var pp := GameState.find_planet(data.seed)
	if pp != null:
		for b: Dictionary in pp.buildings:
			if b.get("constructing", false):
				return true
	return false

## `data` runs another timed process: a level-up or a surface scan.
func _is_processing(data: PlanetData) -> bool:
	if not _scan_fx.is_empty():
		return true
	var pp := GameState.find_planet(data.seed)
	return pp != null and (pp.is_upgrading or not pp.city_upgrading.is_empty() \
		or pp.orbit_upgrading >= 0.0 or not pp.district_upgrading.is_empty())

## Connected for the view's lifetime, unlike _on_building_constructed (which
## connects once a district panel opens), so every finished building sounds.
func _on_building_constructed_sfx(planet_seed: int, _key: String, _building_id: String) -> void:
	if current_data != null and current_data.seed == planet_seed:
		AudioManager.construction_done()

## A district reports its construction progress under its label (buildings use
## "seed:label:uid" keys); 1.0 means it was just built.
func _on_district_progress_sfx(planet_seed: int, key: String, progress: float) -> void:
	if progress >= 1.0 and not key.contains(":") \
			and current_data != null and current_data.seed == planet_seed:
		AudioManager.construction_done()

func _on_upgrade_finished_sfx(planet_seed: int) -> void:
	if current_data != null and current_data.seed == planet_seed:
		AudioManager.process_done()

func _on_unlock_changed(_key: String, _val: bool) -> void:
	_refresh_solar_btn()

func _refresh_solar_btn() -> void:
	pass   # navigation via right-click only


## A right-button gesture started over the globe: { from, drag }.
var _rmb: Dictionary = {}
const RMB_DRAG_PX := 6.0

## GUI dispatch gives panels and their controls first use of the right button.
func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_RIGHT:
		return
	var at := mb.global_position
	if planet_renderer == null or SkillTreeView.is_open or TradePanel.covers(at) \
			or _naming_open or not _is_over_planet_area(at):
		return
	if _is_placing_site():
		if not _mandatory_city:
			_end_district_placement()
			AudioManager.play("click")
	else:
		_rmb = {"from": at, "drag": false}
	accept_event()

## A right-click (released without dragging): a ship's radial menu, the
## selected ship's planet menu, or the context menu (CommandRegistry).
func _on_right_click(at: Vector2) -> void:
	if ColonyTutorial.is_simulation():
		return
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		var ship_hit := _orbital_layer._ship_at(at)
		if ship_hit != null:
			if _orbital_layer._selected_ship != ship_hit:
				_orbital_layer.select_ship(ship_hit)
			_show_radial_menu(ship_hit, at, _orbital_layer)
			return
	# Right-click is for actions only — going back/up lives in the navigation
	# HUD (NavigationManager). With a ship selected, empty space keeps the
	# ship's planet menu.
	if _orbital_layer != null and _orbital_layer._selected_ship != null and _poi_at_screen(at) == null:
		_show_planet_radial_menu(at)
	else:
		_open_context_menu(at)

## The build-list row under the mouse that Force Buy can complete ({} when none).
var _force_row: Dictionary = {}

## F on a hovered build-list row: buys the missing materials (Trade.force_buy),
## then builds one.
func _try_force_buy() -> bool:
	if _force_row.is_empty():
		return false
	var poi: POIData = _force_row["poi"]
	var planet: PlanetData = _force_row["planet"]
	var def: BuildingDef = _force_row["def"]
	var pp := GameState.get_planet(planet.seed)
	if def.is_wonder:
		_begin_wonder_placement(def, poi, planet, true)
		return true
	if not Trade.force_buy(Economy.building_full_cost(pp, def, poi.label)):
		AudioManager.play("error")
		return true
	if _buy_buildings(poi, planet, def, 1) > 0:
		var ov = _force_row.get("overlay")
		if ov != null and is_instance_valid(ov):
			(ov as Node).queue_free()
		_active_slot_dropdown = null
		_force_row = {}
		TooltipManager.hide_tip()
		_build_district_panel(poi, planet)
	return true

func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton and PadScheme.chord_held:
		return
	if event is InputEventMouseMotion:
		if (event as InputEventMouseMotion).relative.length_squared() > 4.0:
			_using_right_stick = false
			if _world_cursor_active:
				_set_world_cursor(false)
	# R3 (Right Stick Press) cycles Map Inspection Mode: Normal -> Overview (Alt+Ctrl) -> Clean (H)
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
			and (event as InputEventJoypadButton).button_index == JOY_BUTTON_RIGHT_STICK \
			and _key_spin_allowed() and not GameState.showcase_mode:
		AudioManager.play("click")
		if not _world_cursor_active and _pad_inspect == PadInspect.NORMAL:
			_set_world_cursor(true)
		else:
			_pad_inspect = (_pad_inspect + 1) % 3
			if _pad_inspect != PadInspect.CLEAN and not _world_cursor_active:
				_set_world_cursor(true)
		get_viewport().set_input_as_handled()
		return
	if _lens_menu_input(event):
		get_viewport().set_input_as_handled()
		return
	# LB / RB in Globe or District Placement mode (when LeftPanel / Trade don't own shoulders): cycle Surface Lenses
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
			and ((event as InputEventJoypadButton).button_index == JOY_BUTTON_LEFT_SHOULDER \
				or (event as InputEventJoypadButton).button_index == JOY_BUTTON_RIGHT_SHOULDER) \
			and _key_spin_allowed() and not GameState.showcase_mode and not TradePanel.is_open:
		var sp_sh := get_node_or_null("SidePanel") as LeftPanel
		var nav_sh := sp_sh != null and sp_sh._nav_active
		if not nav_sh:
			var jb_sh := event as InputEventJoypadButton
			var step_sh := 1 if jb_sh.button_index == JOY_BUTTON_RIGHT_SHOULDER else -1
			if _cycle_lens_pad(jb_sh.device, step_sh):
				get_viewport().set_input_as_handled()
				return
	var force_pressed := (event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo and (event as InputEventKey).keycode == KEY_F) \
		or (event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
			and (event as InputEventJoypadButton).button_index == JOY_BUTTON_Y)
	if force_pressed and not Guide.blocking() and _try_force_buy():
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
			and _key_spin_allowed() and not GameState.showcase_mode:
		if _try_body_hotkey(event as InputEventKey):
			get_viewport().set_input_as_handled()
			return
		if _try_lens_hotkey(event as InputEventKey):
			get_viewport().set_input_as_handled()
			return
	# the Upgrade Tree owns the input; the docked Trade panel only where it is
	if SkillTreeView.is_open or TradePanel.covers(get_viewport().get_mouse_position()):
		if not _rmb.is_empty() and _rmb["drag"]:
			planet_renderer.end_drag()
		_rmb = {}
		return
	if not _is_placing_site() and event is InputEventMouseButton and (event as InputEventMouseButton).double_click \
			and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if _try_follow_lander((event as InputEventMouseButton).global_position):
			get_viewport().set_input_as_handled()
			return
	# ESC / Backspace / Joy B cancels district placement;
	# Enter / Space / Joy A confirms placement at globe center when using controller/keyboard.
	if _is_placing_site() and not _naming_open:
		var cancel := false
		var confirm_center := false
		if event is InputEventKey:
			var cke := event as InputEventKey
			if cke.pressed and not cke.echo:
				cancel = cke.keycode == KEY_ESCAPE or cke.keycode == KEY_BACKSPACE
				confirm_center = (_using_right_stick or _world_cursor_active) and not Narrative.owns_keys() and (cke.keycode == KEY_ENTER \
					or cke.keycode == KEY_KP_ENTER or cke.keycode == KEY_SPACE)
		elif event is InputEventJoypadButton:
			var cjb := event as InputEventJoypadButton
			if cjb.pressed:
				cancel = cjb.button_index == JOY_BUTTON_B
				confirm_center = (_using_right_stick or _world_cursor_active) and cjb.button_index == JOY_BUTTON_A
		if confirm_center and planet_renderer != null:
			_try_place_district(planet_renderer.global_position + planet_renderer.size * 0.5)
			get_viewport().set_input_as_handled()
			return
		# Enter / Space with the mouse aiming: the first press brings up the
		# centre cursor (the spot under it shows), the next places there
		if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
				and (event as InputEventKey).keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE] \
				and not Narrative.owns_keys() and planet_renderer != null:
			_set_world_cursor(true)
			AudioManager.play("click")
			get_viewport().set_input_as_handled()
			return
		if cancel and _mandatory_city:
			get_viewport().set_input_as_handled()   # the first City must be founded
			return
		if cancel:
			_end_district_placement()
			AudioManager.play("click")
			get_viewport().set_input_as_handled()
			return
	# World Center Cursor actions when not in district placement mode and LeftPanel nav is inactive
	if _world_cursor_active and not _is_placing_site() and not _naming_open and _key_spin_allowed() and planet_renderer != null:
		var sp := get_node_or_null("SidePanel") as LeftPanel
		var nav_on := sp != null and sp._nav_active
		if not nav_on:
			var wc_confirm := (event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
					and (event as InputEventJoypadButton).button_index == JOY_BUTTON_A) \
				or (event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
					and ((event as InputEventKey).keycode == KEY_ENTER or (event as InputEventKey).keycode == KEY_KP_ENTER \
						or (event as InputEventKey).keycode == KEY_SPACE))
			# controller X only: a C key here took Cmd/Ctrl+Shift+C from the console
			var wc_context := event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
					and (event as InputEventJoypadButton).button_index == JOY_BUTTON_X
			if wc_confirm:
				_activate_world_cursor()
				get_viewport().set_input_as_handled()
				return
			if wc_context:
				var center := planet_renderer.global_position + planet_renderer.size * 0.5
				_on_right_click(center)
				if ContextMenu._current != null and is_instance_valid(ContextMenu._current) and sp != null:
					sp._nav_active = true
				get_viewport().set_input_as_handled()
				return
	# Pad B in Globe mode (when LeftPanel has no focus): unwind radial menu, active lens, inspect mode, or world cursor
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
			and (event as InputEventJoypadButton).button_index == JOY_BUTTON_B \
			and not _is_placing_site() and not _naming_open and _key_spin_allowed():
		var sp_b := get_node_or_null("SidePanel") as LeftPanel
		if sp_b == null or not sp_b._nav_active:
			if _radial_menu != null:
				_close_radial_menu()
				AudioManager.play("click")
				get_viewport().set_input_as_handled()
				return
			if _role != "" and not ColonyTutorial.is_simulation():
				_set_role("")
				AudioManager.play("click")
				get_viewport().set_input_as_handled()
				return
			if _pad_inspect != PadInspect.NORMAL:
				_pad_inspect = PadInspect.NORMAL
				AudioManager.play("click")
				get_viewport().set_input_as_handled()
				return
			if _world_cursor_active:
				_set_world_cursor(false)
				AudioManager.play("click")
				get_viewport().set_input_as_handled()
				return
	# ESC closes radial menu if open
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and ke.keycode == KEY_ESCAPE and _radial_menu != null:
			_close_radial_menu()
			get_viewport().set_input_as_handled()
			return

	if event is InputEventMouseMotion and not _rmb.is_empty():
		var mm := event as InputEventMouseMotion
		if not _rmb["drag"] \
				and mm.global_position.distance_to(_rmb["from"]) > RMB_DRAG_PX:
			_rmb["drag"] = true
			planet_renderer.begin_drag(_rmb["from"])
		if _rmb["drag"]:
			planet_renderer.drag_to(mm.position)
			if not ColonyTutorial.is_simulation():
				ColonyTutorial.note("turn")
			get_viewport().set_input_as_handled()
			return

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# Tutorial deselect: during generator-district step with panel open,
		# left-click on planet area closes it so ADD DISTRICT becomes visible.
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT \
				and _tut_highlight == "generator_district" and _active_district_poi != null:
			var click := mb.position
			if click.x > _panel_right_edge():
				_tut_highlight_node = null
				_go_up_one_level()
				get_viewport().set_input_as_handled()
				return
		# Close slot dropdown on any click outside it
		if mb.pressed and _active_slot_dropdown != null \
				and is_instance_valid(_active_slot_dropdown):
			var dd_rect := _active_slot_dropdown.get_global_rect()
			if not dd_rect.has_point(get_viewport().get_mouse_position()):
				_active_slot_dropdown.queue_free()
				_active_slot_dropdown = null
		# Finish a globe gesture even if the pointer has moved onto a panel.
		if mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed and not _rmb.is_empty():
			var was_drag: bool = _rmb["drag"]
			var at: Vector2 = _rmb["from"]
			_rmb = {}
			if was_drag:
				planet_renderer.end_drag()
			elif not GameState.showcase_mode and _is_over_planet_area(mb.global_position):
				_on_right_click(at)
			get_viewport().set_input_as_handled()
		# Wheel / pinch only zoom. Leaving the planet view on zoom-out is disabled
		# for now — it will be bound to another control.
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if _is_over_planet_area(mb.global_position):
				_set_zoom_target(_zoom_target / ZOOM_STEP, mb.global_position)
				get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if _is_over_planet_area(mb.global_position):
				_set_zoom_target(_zoom_target * ZOOM_STEP, mb.global_position)
				get_viewport().set_input_as_handled()
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		if _is_over_planet_area(mg.position):
			_set_zoom_target(_zoom_target * mg.factor, mg.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventPanGesture:
		# 2-finger drag moves the globe like a mouse drag: x spins, y tilts.
		var pg := event as InputEventPanGesture
		if _is_over_planet_area(pg.position):
			var r_px := _planet_r_px()
			if r_px > 0.0:
				var spin_r := r_px * maxf(cos(planet_renderer.tilt), 0.35)
				planet_renderer.nudge(pg.delta.x / spin_r, -pg.delta.y / r_px)
			get_viewport().set_input_as_handled()

func load_planet(data: PlanetData) -> void:
	var planet_changed: bool = current_data == null or current_data.seed != data.seed
	if planet_changed:
		_inner_tab_active = "SURFACE"
		_panel_scroll_pos = 0   # reset scroll on planet switch
		_zoom = ZOOM_MIN
		_zoom_target = ZOOM_MIN
		_zoom_vel = 0.0
		planet_renderer.stop_motion()   # no fling carried over from the last world
		planet_renderer.set_tilt(0.0)
		_end_district_placement()
		_orbit_panel_open = false
	current_data = data
	if planet_changed:
		_active_district_poi = null   # clear stale reference on planet switch
	_open_mineral_switchers.clear()
	GameState.active_planet_seed = data.seed
	GameState.cache_planet_data(data)
	_setup_material(data)
	# Sync light state to the renderer for this planet
	planet_renderer.local_time_offset = data.local_time_offset
	planet_renderer.light_angle       = _light_angle
	planet_renderer._update_light_direction()
	_update_panel(data)
	_build_companion_moons(data)
	_build_rings(data)
	_build_system_panel()
	poi_layer.setup(planet_renderer)
	poi_layer.clear_pois()
	_setup_orbital_layer(data.seed)
	_build_details_panel(data)

	_refresh_pois(data)
	if planet_changed:
		_route_cache.clear()
		poi_layer.roads = []
		_set_role("")
	_prepare_planet_maps(data)
	# rotate so the first (primary) POI faces the viewer when arriving at a planet
	if planet_changed and poi_layer._pois.size() > 0:
		planet_renderer.set_rotation_offset(poi_layer._pois[0]["lon"])
	_migrate_orbit(data)
	_setup_companions(data)
	_refresh_active_panel()   # e.g. stay on the City you just added a district to
	call_deferred("_maybe_require_first_city")

## A colonised world with no City yet (a new game's home): the player must pick
## the site of the first City — placement can't be cancelled until it's founded.
## Where a ship lands: a Spaceport's City if one faces us, else the nearest
## visible City / district to the ship. Returns Vector2(lon, lat) radians
## (Vector2.INF when there's nowhere to land).
func _ship_landing_site(ship_pos: Vector2) -> Vector2:
	if current_data == null:
		return Vector2.INF
	var pp := GameState.get_planet(current_data.seed)
	var best: POIData = null
	var best_score := INF
	for poi: POIData in current_data.custom_pois:
		if poi.is_orbital() or poi.constructing:
			continue
		var v: Vector3 = poi_layer.project(deg_to_rad(poi.lon_deg), deg_to_rad(poi.lat_deg))
		if v.z <= 0.0:
			continue
		var score := Vector2(v.x, v.y).distance_to(ship_pos)
		for b: Dictionary in pp.buildings_in_district(poi.label):
			if b.get("building_id", "") == "spaceport":
				score *= 0.25   # strongly prefer the port
		if poi.is_city():
			score *= 0.7
		if score < best_score:
			best_score = score
			best = poi
	if best == null:
		return Vector2.INF
	return Vector2(deg_to_rad(best.lon_deg), deg_to_rad(best.lat_deg))

# ── Neighbouring bodies (zoom out) ──────────────────────────────────────────

## Bodies shown beside `data` when zoomed out: its moons, or — for a moon — its
## planet and sibling moons. Sets _companion_parent.
func _companion_list(data: PlanetData) -> Array[PlanetData]:
	var out: Array[PlanetData] = []
	_companion_parent = null
	if data == null:
		return out
	if data.planet_type == PlanetData.Type.MOON:
		var sd := _system_solar if _system_solar != null else GameState.get_home_solar()
		if sd != null:
			for p: PlanetData in sd.planets:
				if p.moons.has(data):
					_companion_parent = p
					break
		if _companion_parent != null:
			out.append(_companion_parent)
			for m: PlanetData in _companion_parent.moons:
				if m != data:
					out.append(m)
	else:
		for m: PlanetData in data.moons:
			out.append(m)
	return out

## Zooming out past the planet needs the Local System (Lunar Program) and a neighbour.
func _system_zoom_ok() -> bool:
	return GameState.can_view_moon() and _companions != null and not _companions.bodies.is_empty()

func _setup_companions(data: PlanetData) -> void:
	var cont := planet_renderer.get_parent() as Control
	if _companions == null or not is_instance_valid(_companions):
		_companions = CompanionScript.new()
		cont.add_child(_companions)
		_companions.body_clicked.connect(_switch_to_body)
	cont.move_child(_companions, cont.get_child_count() - 1)
	_companions.setup(_companion_list(data), _companion_parent)
	if not _system_zoom_ok() and _zoom_target < ZOOM_MIN:
		_zoom_target = ZOOM_MIN

func _tick_companions() -> void:
	if _companions == null or not is_instance_valid(_companions):
		return
	_companions.light_angle = planet_renderer.light_angle
	# the overlay's small zoom-out (and its way back) isn't the player zooming
	# out to the system: the Moon flashed up top-right after buying the Lunar
	# Program and closing the Upgrade Tree (playtest 12.11)
	if _overlay_zoom_hold and _overlay_restore.is_empty() and absf(_zoom - _zoom_target) < 0.01:
		_overlay_zoom_hold = false
	if _switching_body:
		pass   # the switch animation drives the fade
	elif _overlay_zoom_hold:
		_companions.fade = 0.0
	elif _system_zoom_ok():
		_companions.fade = clampf((ZOOM_MIN - _zoom) / (ZOOM_MIN - ZOOM_SYSTEM), 0.0, 1.0)
	else:
		_companions.fade = 0.0
	_tick_transits()

# ── Flights between bodies ───────────────────────────────────────────────────
# A ship flying to a neighbouring body is a ShipManager journey. Its route is a
# function of travel_progress, rebuilt every frame from where both bodies are
# on screen right now (stand-ins during a switch), so it never breaks: from the
# origin's limb it curves onto the destination orbit, arriving tangent to that
# orbit at the point facing the origin — ShipManager then continues the orbit
# from exactly there (meta "arrival_angle"). The trail is the route behind it.

## Where a body is drawn now: {c, r, rot, tilt} in global px (empty if not shown).
func _body_screen(pd: PlanetData) -> Dictionary:
	if pd == null:
		return {}
	if _switch_ghosts.has(pd) and is_instance_valid(_switch_ghosts[pd]):
		var g: ColorRect = _switch_ghosts[pd]
		var gr := g.get_global_rect()
		return {"c": gr.get_center(), "r": gr.size.y * 0.40,
			"rot": float((g.material as ShaderMaterial).get_shader_parameter("rotation_offset")), "tilt": 0.0}
	if _switching_body:
		return {}
	if pd == current_data:
		var oc := planet_renderer.global_position + planet_renderer.size * 0.5
		if _orbital_layer != null and is_instance_valid(_orbital_layer):
			oc = _orbital_layer.get_global_rect().position + _orbital_layer._center_now()
		return {"c": oc, "r": float(planet_renderer._planet_radius_px),
			"rot": planet_renderer.get_rotation_offset(), "tilt": planet_renderer.tilt}
	if _companions != null and _companions.bodies.has(pd):
		var cc: Vector2 = _companions.center_of(pd)
		if cc.is_finite():
			return {"c": cc, "r": _companions.radius_of(pd), "rot": _companions.spin(), "tilt": 0.0}
	return {}

## A point of `ship`'s orbit around a body drawn per `b` (OrbitalLayer._project
## maths): Vector3(x, y, z) global px, z > 0 = behind the body.
static func _orbit_screen(ship: ShipData, a: float, b: Dictionary) -> Vector3:
	var rr: float = float(b["r"]) * ship.orbit_radius
	var px := rr * cos(a)
	var py := rr * sin(a) * sin(ship.orbit_inclination)
	var pz := rr * sin(a) * cos(ship.orbit_inclination)
	var rot: float = float(b["rot"]) + ship.orbit_node
	var rx := px * cos(rot) + pz * sin(rot)
	var rz := -px * sin(rot) + pz * cos(rot)
	var t: float = b["tilt"]
	var c: Vector2 = b["c"]
	return Vector3(c.x + rx, c.y + py * cos(t) - rz * sin(t), py * sin(t) + rz * cos(t))

func _bodies_in_view() -> Array[PlanetData]:
	var out: Array[PlanetData] = []
	if current_data != null:
		out.append(current_data)
	if _companions != null:
		for b: PlanetData in _companions.bodies:
			out.append(b)
	return out

func _find_body(seed_val: int) -> PlanetData:
	for b: PlanetData in _bodies_in_view():
		if b.seed == seed_val:
			return b
	return null

func _tick_transits() -> void:
	_transits.clear()
	var hid := {}
	var seeds := {}
	for b: PlanetData in _bodies_in_view():
		seeds[b.seed] = true
	for b: PlanetData in _bodies_in_view():
		for ship: ShipData in ShipManager.ships_for(b.seed):
			if ship.is_travelling() and seeds.has(ship.dest_seed) and ship.dest_seed != b.seed:
				_transits.append(ship)
				hid[ship.ship_id] = true
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.hidden_ships = hid   # we draw these, not their old orbit
	if _transit_canvas == null or not is_instance_valid(_transit_canvas):
		_transit_canvas = Control.new()
		_transit_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_transit_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_transit_canvas.z_index = 31   # above switch stand-ins
		_transit_canvas.draw.connect(_draw_transits)
		(planet_renderer.get_parent() as Control).add_child(_transit_canvas)
	_transit_canvas.visible = _orbits_shown
	_transit_canvas.queue_redraw()

# A transfer is three legs over travel_progress (like Apollo's): ride the
# origin's parking orbit up to the burn point, fly the transfer arc, then ride
# the destination orbit for a while — so the journey ends already orbiting.
# The orbit legs are true 3D orbit projections (hidden behind their body); the
# arc leaves and joins them along the orbit direction. Burn / arrival angles
# are chosen once and saved on the ship.
const DEPART_FRAC := 0.2       # share of the journey spent on the origin orbit
const CAPTURE_FRAC := 0.2      # … and on the destination orbit
const DEPART_ARC := 1.4        # radians of parking orbit flown before the burn
const CAPTURE_ARC := 1.0       # radians of destination orbit flown before arrival
const PARKING_RADIUS := 1.15   # origin parking orbit (planet radii)

## The orbit point of `ship` around a body drawn per `b`, at `radius` planet
## radii (default: the ship's own orbit radius).
func _orbit_pt(ship: ShipData, a: float, b: Dictionary, radius := -1.0) -> Vector3:
	var bb := b.duplicate()
	if radius > 0.0:
		bb["r"] = float(b["r"]) * radius / ship.orbit_radius
	return _orbit_screen(ship, a, bb)

static func _hidden_by(v: Vector3, b: Dictionary) -> bool:
	return v.z > 0.0 and Vector2(v.x, v.y).distance_to(b["c"]) < float(b["r"])

## WASD and the controller's right stick turn the globe (X spin, Y tilt), Q/E
## and LT/RT zoom out / in; the arrow keys are LeftPanel's UI navigation.
const KEY_SPIN_SPEED := 1.6   # rad/s at the widest zoom
const KEY_SPIN_EASE  := 5.0   # 1/s — how fast the turn reaches / leaves full speed
enum PadInspect { NORMAL, OVERVIEW, CLEAN }
var _key_spin_vel := Vector2.ZERO   # (spin, tilt) rad/s
var _using_right_stick := false
var _world_cursor_active := false
var _pad_inspect: int = PadInspect.NORMAL

func _set_world_cursor(on: bool) -> void:
	_world_cursor_active = on
	# keys play: tips go by the centre cursor, not the hidden mouse (16.11)
	TooltipManager.set_world_point((planet_renderer.global_position + planet_renderer.size * 0.5) \
		if on and planet_renderer != null else null)
	if on:
		_using_right_stick = true
		var sp := get_node_or_null("SidePanel") as LeftPanel
		if sp != null and sp._nav_active:
			sp._clear_nav_focus()
	else:
		TooltipManager.clear_focus_point()
		var shown := TooltipManager.shown_title()
		if shown.ends_with(" LENS") or shown == "GEOGRAPHY":
			TooltipManager.hide_tip()
	if poi_layer != null:
		poi_layer.set_world_cursor_active(on)

func _activate_world_cursor() -> void:
	if planet_renderer == null:
		return
	var center := planet_renderer.global_position + planet_renderer.size * 0.5
	# in orbit first: the Orbit City and ships aren't on the surface (10.11)
	if _orbital_layer != null and is_instance_valid(_orbital_layer) and _orbital_layer.is_visible_in_tree():
		var st := _orbital_layer._station_poi_at(center - _orbital_layer.global_position)
		if st != "":
			AudioManager.play("click")
			_orbital_layer.station_poi_clicked.emit(st)
			return
		var sh := _orbital_layer._ship_at(center)
		if sh != null:
			AudioManager.play("click")
			_orbital_layer.select_ship(sh)
			return
	if poi_layer != null and poi_layer.trigger_click_at(center):
		return
	_on_planet_clicked(center)

func _tick_key_spin(delta: float) -> void:
	if _switching_body:
		_key_spin_vel = Vector2.ZERO
		return
	var dir := Vector2.ZERO
	if _key_spin_allowed():
		if Input.is_physical_key_pressed(KEY_A):
			dir.x -= 1.0
		if Input.is_physical_key_pressed(KEY_D):
			dir.x += 1.0
		if Input.is_physical_key_pressed(KEY_W):
			dir.y += 1.0
		if Input.is_physical_key_pressed(KEY_S):
			dir.y -= 1.0
		if _is_placing_site() and not _naming_open:
			# placing: the arrows turn the globe too (the panel is shut)
			if Input.is_physical_key_pressed(KEY_LEFT):
				dir.x -= 1.0
			if Input.is_physical_key_pressed(KEY_RIGHT):
				dir.x += 1.0
			if Input.is_physical_key_pressed(KEY_UP):
				dir.y += 1.0
			if Input.is_physical_key_pressed(KEY_DOWN):
				dir.y -= 1.0
		# any key or right-stick turn aims with the centre cursor: Enter / A then picks what is
		# under it (a district, a City, an excavation site …), and in placing
		# places there (10.11: keyboard/controller play); the mouse moving ends it
		var rx := 0.0 if PadScheme.sticks_captured() else Input.get_joy_axis(0, JOY_AXIS_RIGHT_X)
		var ry := 0.0 if PadScheme.sticks_captured() else Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y)
		if absf(rx) > 0.15:
			dir.x += rx
			_using_right_stick = true
		if absf(ry) > 0.15:
			dir.y -= ry
			_using_right_stick = true
		if dir != Vector2.ZERO and not _world_cursor_active and not GameState.showcase_mode:
			_set_world_cursor(true)
		if dir != Vector2.ZERO and _world_cursor_active:
			var sp := get_node_or_null("SidePanel") as LeftPanel
			if sp != null and sp._nav_active and sp._active_nav_root() == sp.get_node_or_null("Layout"):
				sp._clear_nav_focus()
		# with the side panel focused the triggers are bulk-buy sizes, not zoom
		var sp_z := get_node_or_null("SidePanel") as LeftPanel
		var trig_free := not PadScheme.sticks_captured() and not (sp_z != null and sp_z._nav_active)
		var lt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT) if trig_free else 0.0
		var rt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT) if trig_free else 0.0
		# Q zooms out, E in (like LT / RT)
		if Input.is_physical_key_pressed(KEY_Q):
			lt = 1.0
		if Input.is_physical_key_pressed(KEY_E):
			rt = 1.0
		if (lt > 0.15 or rt > 0.15) and planet_renderer != null:
			var zoom_dir := (rt if rt > 0.15 else 0.0) - (lt if lt > 0.15 else 0.0)
			if absf(zoom_dir) > 0.01:
				var center := planet_renderer.global_position + planet_renderer.size * 0.5
				_set_zoom_target(_zoom_target * pow(1.8, zoom_dir * delta), center)
	var target := dir * KEY_SPIN_SPEED / maxf(_zoom, 0.5) * Vector2(1.0, 0.6)
	_key_spin_vel = _key_spin_vel.lerp(target, 1.0 - exp(-delta * KEY_SPIN_EASE))
	if dir == Vector2.ZERO and _key_spin_vel.length_squared() < 1e-4:
		_key_spin_vel = Vector2.ZERO
		return
	if dir != Vector2.ZERO and not ColonyTutorial.is_simulation():
		ColonyTutorial.note("turn")
	if planet_renderer.tilt_locked:
		_key_spin_vel.y = 0.0
	planet_renderer.set_rotation_offset(planet_renderer.get_rotation_offset() + _key_spin_vel.x * delta)
	if _key_spin_vel.y != 0.0:
		planet_renderer.set_tilt(planet_renderer.tilt + _key_spin_vel.y * delta)

func _key_spin_allowed() -> bool:
	var why := _key_spin_block()
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_A) \
			or Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_D) \
			or Input.is_physical_key_pressed(KEY_Q) or Input.is_physical_key_pressed(KEY_E):
		if why != "" and why != _key_spin_warned:
			push_warning("[PlanetaryView] WASD/QE blocked: " + why)   # once per reason
		_key_spin_warned = why
	return why == ""

var _key_spin_warned := ""

## Why the keys can't turn the globe right now ("" when they can).
func _key_spin_block() -> String:
	if SkillTreeView.is_open:
		return "Upgrade Tree open"
	if TradePanel.covers(get_viewport().get_mouse_position()):
		return "mouse over Trade"
	if _naming_open:
		return "naming"
	if Narrative.owns_keys():
		return "story on screen"   # W / S pick its answers
	if StoryDialog.is_open(get_tree()):
		return "excavation open"   # Space / Enter are its own (playtest 16.11)
	if NewsFeed.browsing:
		return "browsing news"   # the keys go through the crawl
	var rb = HUDManager.get("credits_panel")   # untyped: HUDManager ↔ ResourceBar would cycle
	if rb != null and is_instance_valid(rb) and bool(rb.get("browsing")):
		return "browsing the top bar"
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return "typing in %s" % focus.get_path()
	var dc := get_node_or_null("/root/DevConsole")
	if dc != null and bool(dc.get("_open")):
		return "console open"
	return ""

## Picks the burn / arrival angles the first time a route is drawn: the burn on
## the side of the origin facing the destination, the arrival on the side of
## the destination facing the origin (both on the visible side).
func _plan_transfer(ship: ShipData, ob: Dictionary, db: Dictionary) -> void:
	var dir: float = signf(ship.orbit_speed) if ship.orbit_speed != 0.0 else 1.0
	if is_nan(ship.transfer_depart_angle):
		ship.transfer_depart_angle = _facing_angle(ship, ob, db["c"], _depart_radius(ship))
	if is_nan(ship.transfer_arrive_angle):
		ship.transfer_arrive_angle = _facing_angle(ship, db, ob["c"], -1.0) + dir * CAPTURE_ARC

## The orbit a transfer leaves from: traffic its own ring, others the parking orbit.
static func _depart_radius(ship: ShipData) -> float:
	return ship.orbit_radius if ship.ship_type == "freighter" else PARKING_RADIUS

func _facing_angle(ship: ShipData, b: Dictionary, toward: Vector2, radius: float) -> float:
	var c: Vector2 = b["c"]
	var want := (toward - c).normalized()
	var best_a := 0.0
	var best := -INF
	for i in 72:
		var a := TAU * float(i) / 72.0
		var v := _orbit_pt(ship, a, b, radius)
		if v.z > 0.0:
			continue
		var d := (Vector2(v.x, v.y) - c).normalized().dot(want)
		if d > best:
			best = d
			best_a = a
	return best_a

## Where a transfer is at progress p: Vector3(x, y, 1 if hidden behind a body).
## Vector3.INF when an end isn't on screen.
func _transfer_point(ship: ShipData, p: float, ob: Dictionary, db: Dictionary) -> Vector3:
	if ship.ship_type == "freighter":   # traffic: Central Orbit → Central Orbit
		var hp := _hub_route_point(ship, p, ob, db)
		if hp.is_finite():
			return hp
	var dir: float = signf(ship.orbit_speed) if ship.orbit_speed != 0.0 else 1.0
	var burn := ship.transfer_depart_angle
	var entry := ship.transfer_arrive_angle - dir * CAPTURE_ARC
	var park := _depart_radius(ship)
	if p <= DEPART_FRAC:
		var a := burn - dir * DEPART_ARC * (1.0 - p / DEPART_FRAC)
		if ship.ship_type == "freighter":   # traffic leaves from where it orbits
			var lead := fposmod((burn - ship.orbit_angle) * dir, TAU)
			a = ship.orbit_angle + dir * lead * (p / DEPART_FRAC)
		var v := _orbit_pt(ship, a, ob, park)
		return Vector3(v.x, v.y, 1.0 if _hidden_by(v, ob) else 0.0)
	if p >= 1.0 - CAPTURE_FRAC:
		var k := (p - (1.0 - CAPTURE_FRAC)) / CAPTURE_FRAC
		var v := _orbit_pt(ship, entry + dir * CAPTURE_ARC * k, db)
		return Vector3(v.x, v.y, 1.0 if _hidden_by(v, db) else 0.0)
	# transfer arc: leaves the parking orbit and joins the destination orbit
	# along their directions of travel
	var a0 := _orbit_pt(ship, burn, ob, park)
	var a0n := _orbit_pt(ship, burn + dir * 0.05, ob, park)
	var c0 := _orbit_pt(ship, entry, db)
	var c0p := _orbit_pt(ship, entry - dir * 0.05, db)
	var s := Vector2(a0.x, a0.y)
	var e := Vector2(c0.x, c0.y)
	var span := s.distance_to(e)
	var p1 := s + (Vector2(a0n.x, a0n.y) - s).normalized() * span * 0.5
	var p2 := e - (e - Vector2(c0p.x, c0p.y)).normalized() * span * 0.5
	var t := (p - DEPART_FRAC) / (1.0 - DEPART_FRAC - CAPTURE_FRAC)
	var u := 1.0 - t
	var q := s * u * u * u + p1 * 3.0 * u * u * t + p2 * 3.0 * u * t * t + e * t * t * t
	return Vector3(q.x, q.y, 0.0)

func _draw_transits() -> void:
	var cv := _transit_canvas
	var o := cv.global_position
	var mouse := cv.get_global_mouse_position()
	var hovered: ShipData = null
	var hovered_pos := Vector2.ZERO
	for ship: ShipData in _transits:
		var ob := _body_screen(_find_body(ship.orbit_seed))
		var db := _body_screen(_find_body(ship.dest_seed))
		if ob.is_empty() or db.is_empty():
			continue
		_plan_transfer(ship, ob, db)
		var p := clampf(ship.travel_progress, 0.0, 1.0)
		# the route ahead, faint and dashed — traffic throws it out as it sets off
		var reach := clampf(p / 0.12, 0.0, 1.0) if ship.ship_type == "freighter" else 1.0
		var lane_a := 0.30 if ship.ship_type == "freighter" else 0.35
		var end_q := lerpf(p, 1.0, reach)
		var prev := _transfer_point(ship, p, ob, db)
		for q in range(1, 41):
			var cur := _transfer_point(ship, lerpf(p, end_q, float(q) / 40.0), ob, db)
			if q % 2 == 0 and prev.z < 0.5 and cur.z < 0.5:
				cv.draw_line(Vector2(prev.x, prev.y) - o, Vector2(cur.x, cur.y) - o, Color(0.65, 0.85, 1.0, lane_a), 1.0)
			prev = cur
		# trail: the route just behind (hidden where a body covers it)
		const TRAIL := 0.12
		for k in 18:
			var q := p - TRAIL * float(k + 1) / 18.0
			if q < 0.0:
				break
			var tp := _transfer_point(ship, q, ob, db)
			if tp.z < 0.5:
				draw_trail_dot(cv, Vector2(tp.x, tp.y) - o, 1.0 - float(k) / 18.0)
		var at := _transfer_point(ship, p, ob, db)
		if at.z > 0.5:
			continue   # behind a body right now
		var pos := Vector2(at.x, at.y)
		if pos.distance_to(mouse) <= 8.0:
			hovered = ship
			hovered_pos = pos
		var nx := _transfer_point(ship, minf(1.0, p + 0.004), ob, db)
		var heading := (Vector2(nx.x, nx.y) - pos).normalized() if Vector2(nx.x, nx.y).distance_to(pos) > 0.01 else Vector2.RIGHT
		# engine burn, glued to the hull on the side away from the heading
		var burn_at := 0.0 if ship.ship_type == "freighter" else DEPART_FRAC
		if p > burn_at - 0.03 and p < burn_at + 0.12:
			var hue: float = 0.45 + randf() * 0.25
			var f := (pos - o - Vector2.ONE).floor() - (heading * 3.0).round()
			cv.draw_rect(Rect2(f, Vector2(2, 2)), Color(1.0, hue, 0.05, 0.9))
		var col := Color(1.0, 0.92, 0.40) if ship == hovered else Color(1, 1, 1, 0.92)
		draw_ship_sprite(cv, pos - o, ship.ship_type, col)
	if hovered != null:   # same nameplate as ships in orbit
		_draw_transit_label(cv, hovered_pos - o, hovered, ob_center_of(hovered) - o)
		if not _transit_hover:
			AudioManager.play("hover")
		_transit_hover = true
	else:
		_transit_hover = false
	# mid-switch the orbital layer is down: keep the stand-ins' ships flying
	for pd: PlanetData in _switch_ghosts:
		var b := _body_screen(pd)
		if b.is_empty():
			continue
		for ship: ShipData in ShipManager.ships_for(pd.seed):
			if ship.is_travelling():
				continue
			var v := _orbit_screen(ship, ship.orbit_angle, b)
			if _hidden_by(v, b):
				continue
			cv.draw_rect(Rect2(Vector2(v.x, v.y) - o - Vector2(2, 2), Vector2(4, 4)), Color(1, 1, 1, 0.92))

## Screen point of a world's Central Orbit (`b` from _body_screen); z > 0 is
## behind the body. Vector3.INF when it has none.
func _hub_point(seed_val: int, b: Dictionary) -> Vector3:
	var hub := Leveling.orbit_hub(GameState.get_planet_data(seed_val))
	if hub == null or hub.constructing or b.is_empty():
		return Vector3.INF
	var proxy := ShipData.new()   # same orbit maths as ships
	proxy.orbit_radius = hub.orbit_radius
	proxy.orbit_inclination = hub.orbit_inclination
	proxy.orbit_node = hub.orbit_node
	return _orbit_screen(proxy, hub.orbit_angle, b)

## A freighter's place on its hub-to-hub route: leaves its world's Central
## Orbit outward, bends toward the other world and comes in to its Central
## Orbit. z = 1 while over a disc whose hub sits behind it.
func _hub_route_point(ship: ShipData, p: float, ob: Dictionary, db: Dictionary) -> Vector3:
	var ha := _hub_point(ship.orbit_seed, ob)
	var hb := _hub_point(ship.dest_seed, db)
	if not ha.is_finite() or not hb.is_finite():
		return Vector3.INF
	var a := Vector2(ha.x, ha.y)
	var b := Vector2(hb.x, hb.y)
	var ca: Vector2 = ob["c"]
	var cb: Vector2 = db["c"]
	var to_b := (cb - ca).normalized()
	var dist := a.distance_to(b)
	var out_a := ((a - ca).normalized() + to_b).normalized()
	var out_b := ((b - cb).normalized() - to_b).normalized()
	var t := smoothstep(0.0, 1.0, p)
	var q := a.bezier_interpolate(a + out_a * dist * 0.4, b + out_b * dist * 0.4, b, t)
	# a little to the side, by ship, so traffic reads as several ships
	q += to_b.orthogonal() * (float(posmod(hash(ship.ship_id), 5)) - 2.0) * 1.5 * sin(t * PI)
	var hid := (ha.z > 0.0 and q.distance_to(ca) < float(ob["r"])) \
		or (hb.z > 0.0 and q.distance_to(cb) < float(db["r"]))
	return Vector3(q.x, q.y, 1.0 if hid else 0.0)

## The eye button: orbits, ships and the flights between worlds.
var _orbits_shown := true

static func draw_trail_dot(cv: CanvasItem, p: Vector2, a: float) -> void:
	cv.draw_rect(Rect2(p - Vector2(1, 1), Vector2(2, 2)), Color(1.0, 0.65, 0.25, a * 0.55))

## A ship's own pixel art (OrbitalLayer's sprites), unrotated like in orbit.
static func draw_ship_sprite(cv: CanvasItem, pos: Vector2, ship_type: String, col: Color) -> void:
	var p := (pos - Vector2.ONE).floor()
	match ship_type:
		"lander":
			cv.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(6, 4)), col)
			cv.draw_rect(Rect2(p + Vector2(0, -4), Vector2(2, 2)), Color(0.55, 0.75, 1.0, col.a))
			cv.draw_rect(Rect2(p + Vector2(-4, 2), Vector2(2, 2)), Color(col, col.a * 0.8))
			cv.draw_rect(Rect2(p + Vector2(4, 2), Vector2(2, 2)), Color(col, col.a * 0.8))
		"station":
			cv.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(6, 6)), col)
			cv.draw_rect(Rect2(p + Vector2(-8, 0), Vector2(6, 2)), Color(0.30, 0.60, 1.0, col.a))
			cv.draw_rect(Rect2(p + Vector2(4, 0), Vector2(6, 2)), Color(0.30, 0.60, 1.0, col.a))
		_:
			cv.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(2, 2)), col)
			cv.draw_rect(Rect2(p + Vector2(0, -2), Vector2(2, 2)), col)
			cv.draw_rect(Rect2(p, Vector2(2, 2)), col)

var _transit_hover := false

func ob_center_of(ship: ShipData) -> Vector2:
	var b := _body_screen(_find_body(ship.orbit_seed))
	return b["c"] if not b.is_empty() else Vector2.ZERO

## Hover nameplate for a ship between worlds: leader line + name + where to.
func _draw_transit_label(cv: CanvasItem, spos: Vector2, ship: ShipData, from_c: Vector2) -> void:
	var font: Font = ThemeDB.fallback_font
	const FONT_SIZE: int = 10
	var horiz_dir: float = 1.0 if spos.x >= from_c.x else -1.0
	var vert_dir: float = -1.0 if spos.y >= from_c.y else 1.0
	var diag_end := spos + Vector2(horiz_dir * 9.8, vert_dir * 14.0)
	var horiz_end := diag_end + Vector2(horiz_dir * 20.0, 0.0)
	var accent := Color(1.0, 0.95, 0.55, 0.85)
	cv.draw_line(spos, diag_end, Color(accent, 0.65), 1.0, true)
	cv.draw_line(diag_end, horiz_end, Color(accent, 0.65), 1.0, true)
	var dest := GameState.get_planet_data(ship.dest_seed)
	var left := int(ceil((1.0 - ship.travel_progress) * ship.travel_duration))
	var label := "%s → %s // %d:%02d" % [ship.ship_name, dest.planet_name if dest != null else "?",
		floori(float(left) / 60.0), left % 60]
	var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE)
	var label_pos := horiz_end + Vector2(horiz_dir * 3.0, text_size.y * 0.35)
	if horiz_dir < 0.0:
		label_pos.x -= text_size.x
	for ox: int in [-1, 0, 1]:
		for oy: int in [-1, 0, 1]:
			if ox == 0 and oy == 0: continue
			cv.draw_string(font, label_pos + Vector2(ox, oy), label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, Color(0, 0, 0, 0.75))
	cv.draw_string(font, label_pos, label, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, accent)

## A flight reached a body: if we're watching from the other end, follow it.
func _on_ship_arrived_here(ship: ShipData) -> void:
	if current_data == null or ship.ship_type != "lander":
		return
	var dest := _find_body(ship.orbit_seed)
	if not GameState.offline_pending and dest != null and dest != current_data:
		var cc: Vector2 = _companions.center_of(dest)
		if cc.is_finite():
			var r: float = _companions.radius_of(dest) / 0.40
			_switch_to_body(dest, Rect2(cc - Vector2(r, r) * 0.5, Vector2(r, r)))
			return
	_refresh_active_panel()

## Planet radius (fraction of view height) and shader cell count _setup_material
## gives `pd` — so a switch can animate to the body's real on-screen size.
func _base_radius_for(pd: PlanetData) -> float:
	return clampf(0.42 * clampf(pd.planet_size, 0.2, 2.0), 0.10, 0.48) * PLANET_VIEW_SCALE

func _pixel_count_for(pd: PlanetData) -> float:
	var sz := clampf(pd.planet_size, 0.2, 2.0)
	return 140.0 if sz <= 1.2 else roundf(clampf(140.0 * (sz / 1.2), 140.0, 280.0))

## A stand-in body for the switch animation (radius 0.40 of its rect).
## On-screen rect a body's globe fills (radius 0.40 of it), live — follows the
## planet area as the side panel slides.
func _globe_rect(base_radius: float, zoom: float) -> Rect2:
	var cont := planet_renderer.get_parent() as Control
	var centre := planet_renderer.global_position + planet_renderer.size * 0.5
	var sz := Vector2.ONE * cont.size.y * base_radius * zoom / 0.40
	return Rect2(centre - sz * 0.5, sz)

func _body_ghost(pd: PlanetData, rect: Rect2, cells: float) -> ColorRect:
	var g := ColorRect.new()
	g.material = CompanionScript._material_for(pd, rect.size.x)
	(g.material as ShaderMaterial).set_shader_parameter("pixel_count", cells)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	g.z_index = 30
	(planet_renderer.get_parent() as Control).add_child(g)
	g.global_position = rect.position
	g.size = rect.size
	return g

## Clicked a neighbour: it grows into the centre at its real size while this
## body shrinks into the corner slot it will hold, then the view loads it —
## still zoomed out, so the old body is the neighbour now.
func _switch_to_body(pd: PlanetData, from_rect: Rect2) -> void:
	if _switching_body or pd == current_data:
		return
	_switching_body = true
	_end_district_placement()
	AudioManager.play("click")
	# a fade-in still running from the last switch would fight this one
	if _reveal_tween != null and _reveal_tween.is_valid():
		_reveal_tween.kill()
	if _reveal_ghost != null and is_instance_valid(_reveal_ghost):
		_reveal_ghost.queue_free()
	var cont := planet_renderer.get_parent() as Control
	var old := current_data
	var centre := planet_renderer.global_position + planet_renderer.size * 0.5
	# where things end up
	var new_list := _companion_list(pd)
	var new_parent := _companion_parent
	_companion_list(old)   # restore _companion_parent for the current body
	var slots: Dictionary = _companions.predict_rects(new_list, new_parent)
	var old_slot: Rect2 = slots.get(old, Rect2(Vector2(cont.size.x + 40.0, -200.0), Vector2(96, 96)))
	old_slot.position += _companions.global_position
	var cell_new := cont.size.y / _pixel_count_for(pd)
	var cell_old := cont.size.y / _pixel_count_for(old)
	var new_size := Vector2.ONE * cont.size.y * _base_radius_for(pd) * ZOOM_SYSTEM / 0.40
	var old_size := Vector2.ONE * cont.size.y * _base_radius * _zoom / 0.40
	# stand-ins: the clicked body, and ours in place of the live globe
	var g_new := _body_ghost(pd, from_rect, from_rect.size.y * 0.5)
	var g_old := _body_ghost(old, Rect2(centre - old_size * 0.5, old_size), old_size.y / cell_old)
	_switch_ghosts = {pd: g_new, old: g_old}
	# the bigger world always passes in front (going to the Moon and coming back)
	g_old.z_index = 31 if old.planet_size >= pd.planet_size else 29
	_companions.fade = 0.0
	for n: CanvasItem in [_planet_view, poi_layer, _orbital_layer]:
		if n != null and is_instance_valid(n):
			n.modulate.a = 0.0
	# spin + sunlight slide from each body's corner look to its globe look (and
	# back), so neither stand-in pops when it is swapped for the real thing
	var la: float = planet_renderer.light_angle
	var spin0: float = _companions.spin()
	var rot_old: float = planet_renderer.get_rotation_offset()
	var rot_new := spin0
	for p: POIData in pd.custom_pois:
		if not p.is_orbital():
			rot_new = deg_to_rad(p.lon_deg)   # load_planet faces the first district
			break
	var shade := func(g: ColorRect, body: PlanetData, r0: float, r1: float, t: float) -> void:
		var r := lerp_angle(r0, r1, t)
		var m := g.material as ShaderMaterial
		m.set_shader_parameter("rotation_offset", r)
		m.set_shader_parameter("light_direction", CompanionScript.light_dir(la + body.local_time_offset + r))
	shade.call(g_new, pd, spin0, rot_new, 0.0)
	shade.call(g_old, old, rot_old, spin0, 0.0)
	const DUR := 0.8
	var tw := create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tw.tween_method(func(t: float) -> void:
		shade.call(g_new, pd, spin0, rot_new, t)
		shade.call(g_old, old, rot_old, spin0, t), 0.0, 1.0, DUR)
	# targets are re-read every frame: the side panel may slide meanwhile
	var from_new := from_rect
	var from_old := Rect2(centre - old_size * 0.5, old_size)
	tw.tween_method(func(t: float) -> void:
		var live := _globe_rect(_base_radius_for(pd), ZOOM_SYSTEM)
		var r := Rect2(from_new.position.lerp(live.position, t), from_new.size.lerp(live.size, t))
		g_new.global_position = r.position
		g_new.size = r.size
		var slot: Rect2 = _companions.predict_rects(new_list, new_parent).get(old,
			Rect2(Vector2(cont.size.x + 40.0, -200.0), Vector2(96, 96)))
		slot.position += _companions.global_position
		g_old.global_position = from_old.position.lerp(slot.position, t)
		g_old.size = from_old.size.lerp(slot.size, t), 0.0, 1.0, DUR)
	tw.tween_method(func(c: float) -> void: (g_new.material as ShaderMaterial).set_shader_parameter("pixel_count", c),
		from_rect.size.y * 0.5, new_size.y / cell_new, DUR)
	tw.tween_method(func(c: float) -> void: (g_old.material as ShaderMaterial).set_shader_parameter("pixel_count", c),
		old_size.y / cell_old, old_slot.size.y * 0.5, DUR)
	await tw.finished
	if pd.planet_type == PlanetData.Type.MOON or _companion_parent == pd:
		pd.set_meta("__solar_data", _system_solar if _system_solar != null else GameState.get_home_solar())
	_district_reveal = 0.0
	load_planet(pd)
	planet_renderer.set_rotation_offset(rot_new)   # exactly where the stand-in stopped
	_zoom = ZOOM_SYSTEM
	_zoom_target = ZOOM_SYSTEM
	_zoom_vel = 0.0
	_apply_zoom()
	_companions.fade = 1.0
	_planet_view.modulate.a = 1.0
	_switch_ghosts.clear()
	g_old.queue_free()
	# the stand-in dissolves into the real globe; then settlements, lights,
	# markers and orbits come in instead of popping
	var tw2 := create_tween().set_parallel(true)
	_reveal_tween = tw2
	_reveal_ghost = g_new
	tw2.tween_property(g_new, "modulate:a", 0.0, 0.45)
	tw2.tween_property(self, "_district_reveal", 1.0, 1.3).set_delay(0.25) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	for n: CanvasItem in [poi_layer, _orbital_layer]:
		if n != null and is_instance_valid(n):
			tw2.tween_property(n, "modulate:a", 1.0, 0.6).set_delay(0.9)
	tw2.chain().tween_callback(g_new.queue_free)
	_switching_body = false

# ── Moon landing ─────────────────────────────────────────────────────────────

## PREPARE LANDER on an uncolonised Moon (GDD §20.4): pays once, the lander
## is prepared for 30 s at the home Spaceport and then flies on its own.
func _setup_moon_colonize_button(btn: IconButton, data: PlanetData) -> void:
	var refresh := func() -> void:
		if not is_instance_valid(btn):
			return
		var ex := GameState.expedition("lander")
		var lst := String(ex.get("state", ""))
		if lst == "preparing":
			btn.label_text = "PREPARING LANDER…"
			btn.modulate = Color(0.85, 0.9, 1.0)
		elif lst == "launching":
			btn.label_text = "LANDER LIFTING OFF"
			btn.modulate = Color(0.85, 0.9, 1.0)
		elif lst == "orbiting":
			btn.label_text = "LANDER CIRCLING HOME  //  %d%%" % int(round((1.0 - float(ex.get("loop_left", TAU)) / TAU) * 100.0))
			btn.modulate = Color(0.85, 0.9, 1.0)
		else:
			btn.label_text = "PREPARE LANDER"
			btn.modulate = Color.WHITE if GameState.moon_colonize_block(data.seed) == "" else Color(0.6, 0.62, 0.7)
	refresh.call()
	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.autostart = true
	timer.timeout.connect(refresh)
	btn.add_child(timer)
	ProgressFill.attach(btn, UIStyle.color(&"neutral_stroke"), func() -> float:
		var ex := GameState.expedition("lander")
		if String(ex.get("state", "")) != "preparing":
			return -1.0
		return 1.0 - float(ex.get("prep_left", 0.0)) / GameState.LANDER_PREP_SEC, true)
	var colonize_tip := func() -> void:
		var block := GameState.moon_colonize_block(data.seed)
		TooltipManager.show_tip("Colonize " + data.planet_name,
			"Prepare a lander at your home Spaceport (%ds), then it flies to the Moon (%ds) and parks in orbit. Pick where to found your first City here. The first City is free.\n\n" % [
				int(GameState.LANDER_PREP_SEC), int(GameState.MOON_TRANSIT_SEC)]
			+ _full_cost_bb(GameState.LANDER_COST, 0, data, GameState.get_planet(data.seed))
			+ ("" if block == "" else "\n\n" + _bb(block, BB_BAD)))
	btn.mouse_entered.connect(func() -> void: TooltipManager.live(colonize_tip))
	btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	var start_lander := func() -> void:
		if GameState.start_moon_colonization(data.seed):
			AudioManager.play("click")
			refresh.call()
			_go_to_spaceport()   # watch the lander being built at the Spaceport
		else:
			AudioManager.play("error")
	btn.pressed.connect(func() -> void:
		TooltipManager.hide_tip()
		# not met Bolo yet: she waits at the Spaceport's cargo ramp first (narrative
		# bolo_before_moon); the preparation goes on once she is on board, checked again
		if GameState.bolo_intro_route == "" and GameState.moon_colonize_block(data.seed) == "":
			AudioManager.play("click")
			_go_to_spaceport()
			Excavations.play_bolo_spaceport(start_lander)
			return
		start_lander.call())

# ── Objectives card (playtest 31.10) ─────────────────────────────────────────
## Quest-like goals (the final rocket …) sit in the small objectives card at
## the bottom-right (ObjectivesCard), opened by the flag button in the news bar.
var _objectives: ObjectivesCard = null

func _ensure_objectives() -> void:
	if _objectives != null and is_instance_valid(_objectives):
		return
	_objectives = ObjectivesCard.new()
	_objectives.tip_title = "Final rocket"
	_objectives.content.add_child(HeroHeader.create("Objective  //  Civilization Type 1", "FINAL ROCKET",
		ObjectivesCard.HERO_SIZE))
	var pd := GameState.get_planet_data(GameState.home_planet_seed)
	_add_rocket_section(_objectives.content, pd if pd != null else current_data, false)
	add_child(_objectives)
	_place_objectives()

## The tutorial's own objectives card takes the same spot: this one waits
## while that one is up.
func _place_objectives() -> void:
	if _objectives == null or not is_instance_valid(_objectives):
		return
	var tut = TutorialManager.get("_quest_panel")
	var tut_up: bool = tut != null and is_instance_valid(tut) and bool((tut as ObjectivesCard).active)
	tut_up = tut_up or Guide.is_active()   # the AI's tutorial card has the spot first
	# 10.11: the final rocket is a notification now (Inbox TASKS), not a card
	_objectives.active = false and not GameState.showcase_mode and not tut_up

## The final rocket (GDD §20.12–§20.18): its state, cost, target and the button
## that starts its preparation — in the Objectives panel.
func _add_rocket_section(page: Control, data: PlanetData, with_head := true) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	if with_head:   # the Objectives panel shows the name as its hero instead
		var head := Label.new()
		head.text = "FINAL ROCKET"
		_apply_orbitron(head, 10)
		head.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke"))
		box.add_child(head)
	var info := RichTextLabel.new()
	info.bbcode_enabled = true
	info.fit_content = true
	info.scroll_active = false
	info.add_theme_font_size_override("normal_font_size", 10)
	box.add_child(info)
	var btn := IconButton.create("PREPARE ROCKET", "rocket", IconButton.Variant.POSITIVE)
	box.add_child(btn)
	# preparation and flight fill the button like any other build, no countdown digits
	ProgressFill.attach(btn, UIStyle.color(&"neutral_stroke"), func() -> float:
		var ex := GameState.expedition("rocket")
		match String(ex.get("state", "")):
			"preparing":  return 1.0 - float(ex.get("prep_left", 0.0)) / GameState.ROCKET_PREP_SEC
			"in_transit": return 1.0 - float(ex.get("flight_left", 0.0)) / GameState.ROCKET_FLIGHT_SEC
		return -1.0, true)
	var refresh := func() -> void:
		if not is_instance_valid(info):
			return
		var ex := GameState.expedition("rocket")
		var st := String(ex.get("state", ""))
		var tgt := int(ex.get("target_seed", -1))
		var tname := "none yet: pick it in the Solar System view"
		var tpd: PlanetData = GameState.get_planet_data(tgt) if tgt >= 0 else null
		if tpd != null:
			tname = tpd.planet_name
		var lines: Array[String] = []
		lines.append("Moonstone mined on the Moon  %s / 100" % Economy.fmt(minf(GameState.moon_local_moonstone, 100.0)))
		match st:
			"":
				lines.append("Cost  " + _full_cost_bb(GameState.ROCKET_COST, 0, data, GameState.get_planet(data.seed)))
				lines.append("Preparation %ds // flight %ds" % [int(GameState.ROCKET_PREP_SEC), int(GameState.ROCKET_FLIGHT_SEC)])
				btn.label_text = "PREPARE ROCKET"
				var block := GameState.rocket_block()
				if block != "":
					lines.append(_bb(block, BB_BAD))
				btn.visible = true
				btn.disabled = block != ""
			"preparing", "ready":
				lines.append("Target  " + tname)
				if st == "ready":
					lines.append(_bb("Ready: pick its world in the Solar System view (click a ringed planet).", BB_WARN))
				else:
					lines.append("Preparing… pick the target meanwhile.")
				# a way to the Solar System view (playtest 30.10: there was none here)
				btn.label_text = "PICK TARGET IN SOLAR SYSTEM"
				btn.visible = true
				btn.disabled = false
			"in_transit":
				lines.append("On its way to %s" % tname)
				btn.label_text = "ROCKET IN FLIGHT…"
				btn.visible = true
				btn.disabled = true
			"arrived":
				lines.append(_bb("Arrived at %s. Civilization Type 1 reached." % tname, "#8ef59a"))
				btn.visible = false
		info.text = "\n".join(lines)
	refresh.call()
	var timer := Timer.new()
	timer.wait_time = 0.25
	timer.autostart = true
	timer.timeout.connect(refresh)
	box.add_child(timer)
	btn.pressed.connect(func() -> void:
		var rst := GameState.expedition_state("rocket")
		if rst == "preparing" or rst == "ready":
			AudioManager.play("click")
			_go_back()   # the Solar System view, where a right-click on a planet sets the target
			return
		if GameState.start_rocket():
			AudioManager.play("click")
			refresh.call()
		else:
			AudioManager.play("error"))
	page.add_child(box)

## The lander parked in orbit, as an "ORBIT" entry of the Moon's page: from
## here the player initiates colonization (picks the first City's site).
func _add_found_settlement_button(page: Control) -> void:
	var head := Label.new()
	head.text = "ORBIT"
	_apply_orbitron(head, 9)
	head.add_theme_color_override("font_color", UIStyle.color(&"text"))
	page.add_child(head)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _card_panel_style())
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	card.add_child(row)
	var hub_lbl := Label.new()
	hub_lbl.text = "Central Orbit, set up by the lander"
	_apply_orbitron(hub_lbl, 9)
	hub_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	row.add_child(hub_lbl)
	var name_lbl := Label.new()
	name_lbl.text = "Colony Lander"
	_apply_orbitron(name_lbl, 10)
	name_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_bright"))
	row.add_child(name_lbl)
	var scanned := GameState.is_scanned(current_data.seed)
	var paid := GameState.landing_paid.has(current_data.seed)
	var note := Label.new()
	note.text = ("Surface scanned: look around with the lenses at the bottom first. " if scanned \
		else "Scan the surface first (free) to see where things thrive. ") \
		+ ("Initiate colonization and pick the site of the first City." if paid \
		else "Landing the first City: %s." % Economy.cost_text(GameState.LANDING_COST))
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_apply_orbitron(note, 8)
	note.add_theme_color_override("font_color", UIStyle.color(&"text"))
	row.add_child(note)
	page.add_child(card)
	var btn := IconButton.create("INITIATE COLONIZATION", "planet", IconButton.Variant.POSITIVE)
	btn.pressed.connect(_begin_lunar_landing)
	if not scanned:
		var scan_btn := IconButton.create("SCAN SURFACE", "explore", IconButton.Variant.DEFAULT, "free")
		scan_btn.pressed.connect(func() -> void: _start_surface_scan(current_data))
		page.add_child(scan_btn)
		btn.disabled = true
		btn.tooltip_text = "Scan the surface first"
	elif not paid and not Economy.can_pay(GameState.LANDING_COST):
		btn.disabled = true
		btn.tooltip_text = Economy.cost_block(GameState.LANDING_COST)
	if not paid:
		btn.counter = Economy.cost_text(GameState.LANDING_COST)
	page.add_child(btn)

## The lander leaves the home Spaceport: when the home world is on screen it
## lifts off from the Capital like a station launch, then GameState lets it
## lap the planet once and sends it to the Moon.
func _on_expedition_changed(kind: String) -> void:
	if kind != "lander" or current_data == null or GameState.showcase_mode or GameState.offline_pending:
		return
	var ex := GameState.expedition("lander")
	if String(ex.get("state", "")) != "launching" or bool(ex.get("animating", false)):
		return
	if current_data.seed != GameState.home_planet_seed:
		return
	var pad := _spaceport_pad(current_data)
	if pad == null:
		return
	ex["animating"] = true
	_rotate_to_lon(pad.lon_deg, 0.5)
	_play_rocket_animation(current_data.seed, pad, _on_lander_lifted, "", "Colony Lander", "lander")
	_refresh_active_panel()

## The district that holds the finished Spaceport, or the first City.
func _spaceport_pad(data: PlanetData) -> POIData:
	var pad: POIData = null
	var pp := GameState.get_planet(data.seed)
	for p: POIData in data.custom_pois:
		if not p.is_orbital() and not p.constructing:
			if pp.buildings_in_district(p.label).any(
					func(b: Dictionary) -> bool: return b.get("building_id", "") == "spaceport" and not b.get("constructing", false)):
				return p
			if pad == null and p.is_city():
				pad = p
	return pad

## After PREPARE LANDER: fly to the home world and show the Spaceport's district
## (its panel shows the build; its marker gets a construction bar).
var _focus_spaceport_pending := false

func _go_to_spaceport() -> void:
	var home := GameState.get_planet_data(GameState.home_planet_seed)
	if home == null:
		return
	_focus_spaceport_pending = true
	if current_data != null and current_data.seed != home.seed:
		var from := Rect2()
		var cc: Vector2 = _companions.center_of(home) if _companions != null else Vector2.INF
		if cc.is_finite():
			var cr: float = _companions.radius_of(home) / 0.40
			from = Rect2(cc - Vector2(cr, cr) * 0.5, Vector2(cr, cr))
		_switch_to_body(home, from)

func _tick_spaceport_focus() -> void:
	# the lander's build as a construction bar on the Spaceport's marker
	var bars := {}
	var ex := GameState.expedition("lander")
	if current_data != null and current_data.seed == GameState.home_planet_seed \
			and String(ex.get("state", "")) == "preparing":
		var pad := _spaceport_pad(current_data)
		if pad != null:
			bars[pad.label] = 1.0 - float(ex.get("prep_left", 0.0)) / GameState.LANDER_PREP_SEC
	poi_layer.extra_progress = bars
	if not _focus_spaceport_pending or _switching_body or current_data == null \
			or current_data.seed != GameState.home_planet_seed:
		return
	_focus_spaceport_pending = false
	var pad2 := _spaceport_pad(current_data)
	if pad2 == null:
		return
	_focus_on_site(pad2.lon_deg, pad2.lat_deg, 0.6)
	_set_zoom_target(maxf(_zoom_target, 1.8), Vector2.INF)
	_reveal_panel()
	_build_district_panel(pad2, current_data)
	_select_district_on_planet(pad2.label)

# ── Big moments on the globe (playtest 12.11 K44/K46) ───────────────────────

## Rings run out from the globe and it brightens for a moment (a planet level up).
func _planet_pulse(col: Color) -> void:
	var cont := planet_renderer.get_parent() as Control
	if cont == null:
		return
	var fx := Control.new()
	fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	cont.add_child(fx)
	var st := {"t": 0.0}
	fx.draw.connect(func() -> void:
		var c := planet_renderer.global_position + planet_renderer.size * 0.5 - fx.get_global_rect().position
		var r0: float = planet_renderer._planet_radius_px
		for i in 3:
			var k := clampf((float(st["t"]) - float(i) * 0.22) / 1.3, 0.0, 1.0)
			if k > 0.0 and k < 1.0:
				fx.draw_arc(c, r0 * (1.0 + ease(k, 0.5) * 0.7), 0.0, TAU, 96, Color(col, (1.0 - k) * 0.8), 3.0 * (1.0 - k) + 1.0, true))
	var tw := fx.create_tween()
	tw.tween_method(func(v: float) -> void:
		st["t"] = v
		fx.queue_redraw(), 0.0, 2.0, 2.0)
	tw.tween_callback(fx.queue_free)
	var glow := planet_renderer.create_tween()
	planet_renderer.self_modulate = Color(1.45, 1.35, 1.15)
	glow.tween_property(planet_renderer, "self_modulate", Color.WHITE, 1.2).set_trans(Tween.TRANS_SINE)

## The Moon just came into reach: once the Upgrade Tree is closed and the view
## is the home world, back away to show it in its corner and ring it.
func _tick_moon_reveal() -> void:
	if not GameState.has_meta("moon_reveal_pending") or SkillTreeView.is_open or _overlay_zoom_hold \
			or _switching_body or current_data == null or current_data.seed != GameState.home_planet_seed:
		return
	GameState.remove_meta("moon_reveal_pending")
	await get_tree().create_timer(0.6).timeout
	reveal_moon()

func reveal_moon() -> void:
	var moon := GameState.home_moon()
	if moon == null or current_data == null:
		return
	if current_data.seed != GameState.home_planet_seed and current_data.seed != moon.seed:
		NewsFeed.go_to({"seed": moon.seed})
		return
	if current_data.seed == moon.seed:
		_show_planet_overview()
		return
	if not _system_zoom_ok():
		_setup_companions(current_data)
	_set_zoom_target(ZOOM_SYSTEM, Vector2.INF)
	if _companions != null and is_instance_valid(_companions):
		_companions.highlight(moon, 8.0)

# ── Moon lander: orbit, departure and camera follow ──────────────────────────

## Planet-frame direction (OrbitalLayer's frame) of a surface point.
static func _frame_dir(lon: float, lat: float) -> Vector3:
	return Vector3(cos(lat) * sin(lon), -sin(lat), -cos(lat) * cos(lon))

## The lander's orbit starts exactly where its lift-off ended and carries on in
## the direction it was flying (so it reads as one continuous flight).
func _fit_lander_orbit(ship: ShipData, d: Dictionary) -> void:
	var fallback := Vector2(float(d["poi_lon"]) + float(d["sweep_target"]), float(d["lat_target"]))
	var a: Vector2 = d.get("last_abs", fallback)
	var b: Vector2 = d.get("prev_abs", a)
	var p := _frame_dir(a.x, a.y)
	var tdir := _frame_dir(b.x, b.y)
	tdir = p - tdir
	tdir -= p * tdir.dot(p)
	if tdir.length() < 1e-6:
		tdir = p.cross(Vector3.UP)
		if tdir.length() < 1e-6:
			tdir = Vector3.RIGHT
	tdir = tdir.normalized()
	var nrm := p.cross(tdir).normalized()
	var inc := acos(clampf(-nrm.y, -1.0, 1.0))
	var node := atan2(nrm.x, nrm.z) if sin(inc) > 1e-5 else 0.0
	var u := Vector3(cos(node), 0.0, -sin(node))
	var w := Vector3(cos(inc) * sin(node), sin(inc), cos(inc) * cos(node))
	ship.orbit_inclination = inc
	ship.orbit_node = node
	ship.orbit_angle = atan2(p.dot(w), p.dot(u))
	ship.orbit_radius = 1.06
	ship.orbit_speed = absf(ship.orbit_speed) if ship.orbit_speed != 0.0 else 0.1

## The lander ship in the home orbit (null when it isn't there).
func _home_lander_ship() -> ShipData:
	if GameState.expedition_state("lander") != "orbiting":
		return null
	var id := String(GameState.expedition("lander").get("ship_id", ""))
	for sh: ShipData in ShipManager.ships_for(GameState.home_planet_seed):
		if sh.ship_id == id:
			return sh
	return null

## The lander's rocket while it lifts off (its animation record), or {}.
func _lander_rocket() -> Dictionary:
	for d: Dictionary in _rocket_anims:
		if String(d.get("ship_type", "")) == "lander" and is_instance_valid(d.get("rocket")):
			return d
	return {}

## Screen direction of the Moon from a point: its corner slot when shown,
## else up-right (where the corner slots are).
func _moon_dir_from(p: Vector2) -> Vector2:
	var moon := GameState.home_moon()
	if moon != null and _companions != null:
		var cc: Vector2 = _companions.center_of(moon)
		if cc.is_finite() and cc.distance_to(p) > 1.0:
			return (cc - p).normalized()
	return Vector2(0.75, -0.66).normalized()

## While the home world is on screen, the orbiting lander leaves at the point
## of its orbit that heads for the Moon (after at least ~40% of a lap).
func _tick_lander_watch() -> void:
	if GameState.offline_pending or current_data == null or current_data.seed != GameState.home_planet_seed:
		return
	var ship := _home_lander_ship()
	if ship == null or _orbital_layer == null or not is_instance_valid(_orbital_layer) or not _depart_fx.is_empty():
		return
	var ex := GameState.expedition("lander")
	ex["watched_ms"] = Time.get_ticks_msec()
	if float(ex.get("loop_left", TAU)) > TAU * 0.6:
		return
	var v0 := _orbital_layer._project(ship, ship.orbit_angle)
	if _orbital_layer._is_occluded(v0):
		return
	var v1 := _orbital_layer._project(ship, ship.orbit_angle + 0.02 * signf(ship.orbit_speed))
	var dir := Vector2(v1.x - v0.x, v1.y - v0.y)
	if dir.length() < 1e-4:
		return
	var lc := _orbital_layer.get_global_rect().position + _orbital_layer._center_now()
	var p0 := lc + Vector2(v0.x, v0.y)
	if dir.normalized().dot(_moon_dir_from(p0)) > 0.92:
		_start_lander_departure(ship, p0, dir.normalized())

# departure: { t, dur, p0, dir, target, ring: PackedVector2Array, trail: Array }
var _depart_fx: Dictionary = {}
var _depart_canvas: Control = null
const DEPART_SEC := 2.6

func _start_lander_departure(ship: ShipData, p0: Vector2, dir: Vector2) -> void:
	var lc := _orbital_layer.get_global_rect().position + _orbital_layer._center_now()
	var ring := PackedVector2Array()
	var ring_vis := PackedByteArray()
	for i in 91:   # the orbit ahead of the ship, closed by the departure
		var v := _orbital_layer._project(ship, ship.orbit_angle + signf(ship.orbit_speed) * TAU * float(i) / 90.0)
		ring.append(lc + Vector2(v.x, v.y))
		ring_vis.append(0 if _orbital_layer._is_occluded(v) else 1)
	var moon := GameState.home_moon()
	var target := p0 + _moon_dir_from(p0) * 1600.0
	if moon != null and _companions != null and _companions.center_of(moon).is_finite():
		target = _companions.center_of(moon)
	_depart_fx = {"t": 0.0, "p0": p0, "dir": dir, "target": target, "ring": ring,
		"ring_vis": ring_vis, "trail": [], "pos": p0}
	if _depart_canvas == null or not is_instance_valid(_depart_canvas):
		_depart_canvas = Control.new()
		_depart_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_depart_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_depart_canvas.z_index = 40
		_depart_canvas.draw.connect(_draw_lander_departure)
		(planet_renderer.get_parent() as Control).add_child(_depart_canvas)
	AudioManager.play("rocket", -6.0)
	GameState.depart_lander_now()   # the flight to the Moon starts now

func _tick_departure_fx(delta: float) -> void:
	if _depart_fx.is_empty():
		return
	_depart_fx["t"] = float(_depart_fx["t"]) + delta
	var k := clampf(float(_depart_fx["t"]) / DEPART_SEC, 0.0, 1.0)
	var s := k * k   # accelerating
	var p0: Vector2 = _depart_fx["p0"]
	var c: Vector2 = p0 + (_depart_fx["dir"] as Vector2) * 220.0
	var tg: Vector2 = _depart_fx["target"]
	var pos := p0.lerp(c, s).lerp(c.lerp(tg, s), s)
	_depart_fx["pos"] = pos
	var trail: Array = _depart_fx["trail"]
	trail.push_front(pos)
	while trail.size() > 22:
		trail.pop_back()
	if is_instance_valid(_depart_canvas):
		_depart_canvas.queue_redraw()
	if k >= 1.0:
		_depart_fx = {}
		if is_instance_valid(_depart_canvas):
			_depart_canvas.queue_redraw()
		# step back so the flight between the worlds is in view
		if current_data != null and current_data.seed == GameState.home_planet_seed:
			_set_zoom_target(ZOOM_SYSTEM, Vector2.INF)

func _draw_lander_departure() -> void:
	if _depart_fx.is_empty():
		return
	var cv := _depart_canvas
	var o := cv.get_global_rect().position
	var k := clampf(float(_depart_fx["t"]) / DEPART_SEC, 0.0, 1.0)
	# the orbit line closes behind the ship as it speeds away
	var ring: PackedVector2Array = _depart_fx["ring"]
	var vis: PackedByteArray = _depart_fx["ring_vis"]
	var keep := int(float(ring.size()) * clampf(1.0 - k * 1.6, 0.0, 1.0))
	var start := ring.size() - keep
	for i in range(maxi(start, 1), ring.size()):
		if vis[i] == 1 and vis[i - 1] == 1 and (i % 6) < 3:
			cv.draw_line(ring[i - 1] - o, ring[i] - o, Color(1, 1, 1, 0.35 * (1.0 - k)), 1.2, true)
	# exhaust trail
	var trail: Array = _depart_fx["trail"]
	for i in trail.size():
		var a := (1.0 - float(i) / float(trail.size())) * 0.8
		var tp: Vector2 = trail[i]
		cv.draw_rect(Rect2(tp - o - Vector2(1, 1), Vector2(2, 2)), Color(1.0, 0.7, 0.3, a))
	# the lander
	var pos: Vector2 = _depart_fx["pos"]
	cv.draw_rect(Rect2(pos - o - Vector2(2, 2), Vector2(5, 5)), Color(0.95, 0.97, 1.0))

# ── Camera follow (double-click the lander) ──────────────────────────────────
var _cam_follow_lander := false

func _tick_follow_ship(delta: float) -> void:
	var ship: ShipData = null
	if current_data != null:
		for sh: ShipData in ShipManager.ships_for(current_data.seed):
			if sh.ship_id == _cam_follow_ship_id:
				ship = sh
	# let go when the player drags, or the ship lands / leaves this world
	if planet_renderer._dragging or ship == null or ship.is_travelling() or ship.traffic_state == "pad" \
			or _orbital_layer == null or not is_instance_valid(_orbital_layer):
		_cam_follow_ship_id = ""
		return
	var f := _orbital_layer._frame_point(ship, ship.orbit_angle).normalized()
	_follow_step(atan2(f.x, -f.z), asin(clampf(-f.y, -1.0, 1.0)), delta)

## Turns the globe toward (rot, tilt) on a spring, easing in and out.
func _follow_step(rot: float, tilt: float, delta: float) -> void:
	var r := Spring.damp_angle(planet_renderer.get_rotation_offset(), _follow_vel.x, rot, FOLLOW_TIME, delta)
	var t := Spring.damp(planet_renderer.tilt, _follow_vel.y, tilt, FOLLOW_TIME, delta)
	planet_renderer.set_rotation_offset(r.x)
	planet_renderer.set_tilt(t.x)
	_follow_vel = Vector2(r.y, t.y)

## Where the lander is on screen right now (Vector2.INF if not here).
func _lander_screen_pos() -> Vector2:
	if not _depart_fx.is_empty():
		return _depart_fx["pos"]
	var d := _lander_rocket()
	if not d.is_empty():
		return (d["container"] as Control).get_global_rect().position + (d["rocket"] as Control).position
	var ship := _home_lander_ship()
	if ship != null and current_data != null and current_data.seed == GameState.home_planet_seed \
			and _orbital_layer != null and is_instance_valid(_orbital_layer):
		var v := _orbital_layer._project(ship, ship.orbit_angle)
		if not _orbital_layer._is_occluded(v):
			return _orbital_layer.get_global_rect().position + _orbital_layer._center_now() + Vector2(v.x, v.y)
	return Vector2.INF

## Surface point under the lander (lon, lat), for the follow camera; INF if none.
func _lander_lonlat() -> Vector2:
	var d := _lander_rocket()
	if not d.is_empty():
		return Vector2(float(d["poi_lon"]) + float(d["lon_sweep"]), float(d["poi_lat"]) + float(d["lat_sweep"]))
	var ship := _home_lander_ship()
	if ship != null and _orbital_layer != null and is_instance_valid(_orbital_layer):
		var f := _orbital_layer._frame_point(ship, ship.orbit_angle).normalized()
		return Vector2(atan2(f.x, -f.z), asin(clampf(-f.y, -1.0, 1.0)))
	return Vector2.INF

var _cam_follow_ship_id := ""   # any other ship in this world's orbit

func _try_follow_lander(at: Vector2) -> bool:
	var p := _lander_screen_pos()
	if not p.is_finite() or p.distance_to(at) > 18.0:
		# any other ship here (freighters, shuttles): double-click follows it too
		if _orbital_layer != null and is_instance_valid(_orbital_layer):
			var hit := _orbital_layer._ship_at(at, true)
			if hit != null:
				_cam_follow_ship_id = hit.ship_id
				_cam_follow_lander = false
				_cam_follow_anim = {}
				planet_renderer.stop_motion()
				AudioManager.play("click")
				_show_unlock_toast("Following %s" % hit.ship_name, "Drag the planet to release the camera.")
				return true
		return false
	_cam_follow_ship_id = ""
	_cam_follow_lander = true
	_cam_follow_anim = {}
	planet_renderer.stop_motion()
	AudioManager.play("click")
	_show_unlock_toast("Following the lander", "Drag the planet to release the camera.")
	return true

## Playtest 12.11 (K45): the camera follows a launch on its own, from the pad
## to its orbit; dragging the globe lets go. The lander keeps its own follow.
var _cam_follow_anim: Dictionary = {}

func _auto_follow_launch(anim_d: Dictionary, ship_type: String) -> void:
	if current_data == null or int(anim_d.get("planet_seed", -1)) != current_data.seed:
		return
	planet_renderer.stop_motion()
	if ship_type == "lander":
		_cam_follow_ship_id = ""
		_cam_follow_lander = true
		_cam_follow_anim = {}
		return
	if _cam_follow_lander:
		return   # the lander's flight comes first
	_cam_follow_ship_id = ""
	_cam_follow_anim = anim_d

## Follows the launch in _cam_follow_anim; false when there is none (any more).
func _tick_follow_launch(delta: float) -> bool:
	if _cam_follow_anim.is_empty():
		return false
	var d := _cam_follow_anim
	if planet_renderer._dragging or bool(d.get("_finished", false)) or not is_instance_valid(d.get("rocket")) \
			or current_data == null or int(d.get("planet_seed", -1)) != current_data.seed:
		_cam_follow_anim = {}
		return false
	_follow_step(float(d["poi_lon"]) + float(d["lon_sweep"]), float(d["poi_lat"]) + float(d["lat_sweep"]), delta)
	return true

func _tick_cam_follow(delta: float) -> void:
	if planet_renderer._dragging and _focus_tween != null and _focus_tween.is_valid():
		_focus_tween.kill()   # the player took the camera
	if _cam_follow_ship_id == "" and not _cam_follow_lander and _cam_follow_anim.is_empty():
		_follow_vel = Vector2.ZERO   # a new follow starts from rest
	if _tick_follow_launch(delta):
		return
	if _cam_follow_ship_id != "":
		_tick_follow_ship(delta)
		return
	if not _cam_follow_lander:
		return
	if planet_renderer._dragging or current_data == null or current_data.seed != GameState.home_planet_seed:
		_cam_follow_lander = false
		return
	if not _depart_fx.is_empty():
		return   # the departure plays in screen space
	var ll := _lander_lonlat()
	if not ll.is_finite():
		if GameState.expedition_state("lander") != "launching":
			_cam_follow_lander = false   # it has left this world
		return
	_follow_step(ll.x, ll.y, delta)

func _on_lander_lifted() -> void:
	var newest: ShipData = null
	for sh: ShipData in ShipManager.ships_for(GameState.home_planet_seed):
		if sh.ship_type == "lander" and not sh.is_travelling():
			newest = sh
	GameState.lander_in_orbit(newest)

## Opens the Moon with its orbit in view and the lander card on screen (the
## HUD's "lander reached the Moon" notice).
func focus_lander_at(moon_seed: int) -> void:
	var moon := GameState.get_planet_data(moon_seed)
	if moon == null:
		return
	if current_data != null and current_data.seed != moon_seed:
		var from := Rect2()
		var cc: Vector2 = _companions.center_of(moon) if _companions != null else Vector2.INF
		if cc.is_finite():
			var cr: float = _companions.radius_of(moon) / 0.40
			from = Rect2(cc - Vector2(cr, cr) * 0.5, Vector2(cr, cr))
		_switch_to_body(moon, from)
	_set_zoom_target(ZOOM_MIN, Vector2.INF)
	_reveal_panel()
	_show_planet_overview()

## A news item was clicked (NewsFeed.go_to): { seed, label } turns the camera
## to that district / City and opens its panel; { seed, lon, lat } turns to a
## spot (an excavation); { seed } shows the world. Another world is opened first
## (its Moon or parent in place, any other through a scene change).
func focus_news_location(loc: Dictionary) -> void:
	var seed_val := int(loc.get("seed", -1))
	var pd := GameState.get_planet_data(seed_val)
	if pd == null:
		return
	if current_data == null or current_data.seed != seed_val:
		var related := current_data != null and (pd.planet_type == PlanetData.Type.MOON \
			or current_data.planet_type == PlanetData.Type.MOON)
		if not related or _switching_body:
			GameState.set_meta("focus_news", loc)
			pd.set_meta("__solar_data", GameState.get_home_solar())
			SceneTransition.go("res://scenes/planetary/PlanetaryView.tscn", pd)
			return
		await _switch_to_body(pd, Rect2())
		if current_data == null or current_data.seed != seed_val:
			return
	_reveal_panel()
	var globe_c := planet_renderer.global_position + planet_renderer.size * 0.5
	var poi := _find_poi(current_data, String(loc.get("label", "")))
	if poi != null and not poi.constructing:
		if poi.is_orbital():
			_build_orbit_panel(current_data)
		elif poi.is_city():
			_build_city_panel(poi, current_data)
			_focus_city(poi)
		else:
			_focus_on_site(poi.lon_deg, poi.lat_deg, 0.5)
			_set_zoom_target(maxf(_zoom_target, CITY_FOCUS_ZOOM), globe_c)
			_build_district_panel(poi, current_data)
	elif poi != null:
		_focus_on_site(poi.lon_deg, poi.lat_deg, 0.5)
		_set_zoom_target(maxf(_zoom_target, CITY_FOCUS_ZOOM), globe_c)
	elif loc.has("lon"):
		_focus_on_site(rad_to_deg(float(loc["lon"])), rad_to_deg(float(loc["lat"])), 0.5)
		_set_zoom_target(maxf(_zoom_target, CITY_FOCUS_ZOOM), globe_c)
	else:
		_show_planet_overview()

func _begin_lunar_landing() -> void:
	var city_def := DistrictDef.find(DistrictDef.Type.CITY)
	if city_def == null or current_data == null:
		return
	# the landing module is paid once; a cancelled site choice can be retried free
	if not GameState.landing_paid.has(current_data.seed):
		if not Economy.pay(GameState.LANDING_COST):
			AudioManager.play("error")
			return
		GameState.landing_paid[current_data.seed] = true
		GameState.save()
	if GameState.moon_lander(current_data.seed) == null:   # the module undocks from the Central Orbit
		GameState.spawn_lander_from_hub(current_data.seed)
	AudioManager.play("click")
	_lunar_landing = true
	_begin_district_placement(city_def)

## Where the transfer flight hands over to the lander's orbit: beside the moon,
## on the side the home world is on.
func _lander_entry_point(center: Vector2, r_px: float, home: Vector2) -> Vector2:
	var dir := (home - center).normalized() if home.is_finite() else Vector2(0.7, -0.7)
	return center + dir * r_px * 1.35

## The colony lander is a real ship in the moon's orbit (OrbitalLayer draws,
## spins and lands it). Here: make sure it exists while it should, and park a
## freshly arrived one where the transfer flight came in.
func _tick_lander(_delta: float) -> void:
	if _lunar_landing and _placing_def == null and not _naming_open and not _lander_descending:
		_lunar_landing = false   # placement was cancelled: the module docks back
		if current_data != null and GameState.moon_lander(current_data.seed) != null:
			ShipManager.remove_ship(current_data.seed, GameState.moon_lander(current_data.seed).ship_id)
	if current_data == null or current_data.planet_type != PlanetData.Type.MOON:
		return
	var pp := GameState.get_planet(current_data.seed)
	if pp.lander_state != 1 or _lander_descending:
		return
	if Leveling.orbit_hub(current_data) == null:   # saves from before the Central Orbit
		GameState.deploy_central_orbit(current_data.seed)
	var ship := GameState.moon_lander(current_data.seed)
	if ship == null:
		if not _lunar_landing:
			return   # only the Central Orbit is up there until colonization starts
		ship = GameState.spawn_lander_from_hub(current_data.seed)
	if ship.has_meta("aim_home") and _orbital_layer != null and is_instance_valid(_orbital_layer) \
			and _orbital_layer._planet_radius > 0.0:
		ship.remove_meta("aim_home")
		var lc := _orbital_layer.get_global_rect().position + _orbital_layer._center_now()
		var home_c: Vector2 = _companions.center_of(_companion_parent) \
			if _companions != null and _companion_parent != null else Vector2.INF
		var want := _lander_entry_point(lc, _orbital_layer._planet_radius, home_c)
		var best_a := ship.orbit_angle
		var best_d := INF
		for i in 72:
			var a := TAU * float(i) / 72.0
			var v := _orbital_layer._project(ship, a)
			if _orbital_layer._is_occluded(v):
				continue
			var d := (lc + Vector2(v.x, v.y)).distance_to(want)
			if d < best_d:
				best_d = d
				best_a = a
		ship.orbit_angle = best_a
		_orbital_layer._reveal[ship.ship_id] = {"progress": 0.0, "spawn_angle": best_a}

## The lander leaves its orbit and comes down on `site` (OrbitalLayer → DescentFX);
## the City is founded at touchdown.
func _land_lander(nm: String, def: DistrictDef, site: Vector2) -> void:
	var data := current_data
	var ship := GameState.moon_lander(data.seed)
	if ship == null:
		ship = GameState.spawn_lander_from_hub(data.seed)
	_lander_descending = true
	AudioManager.play("rocket", -6.0)
	_orbital_layer.start_landing(ship, site,
		func() -> void:
			_lander_descending = false
			_lunar_landing = false
			if GameState.moon_lander(data.seed) != null:
				ShipManager.remove_ship(data.seed, GameState.moon_lander(data.seed).ship_id)
			if current_data != data:
				return
			AudioManager.play("construct")
			GameState.mark_landed(data.seed)
			_spawn_district(data, nm, def, site, "")
			poi_layer.spawn_floating_text(rad_to_deg(site.x), rad_to_deg(site.y), "Touchdown!", Color(0.65, 1.0, 0.7), 14))

func _maybe_require_first_city(from_button := false) -> void:
	if ColonyTutorial.active():
		var first_city := ColonyTutorial.host(current_data, "city")
		if first_city != null and first_city.constructing:
			return
		if current_data == null or not FeatureMap.has_map(current_data.seed):
			return
	if _ui_held and not _awaiting_capital(current_data):
		_release_ui()   # the Capital stands: the interface comes in
	if current_data == null or _placing_def != null or _naming_open:
		return
	if not _awaiting_capital(current_data):
		return
	var city_def := DistrictDef.find(DistrictDef.Type.CITY)
	if city_def == null:
		return
	if not ColonyTutorial.permits_district(city_def.id):
		return
	if ColonyTutorial.is_simulation() and not from_button:
		if not _panel_open:
			_reveal_panel()
			_build_planet_overview(current_data)
		return
	if GameState.story_flags.has(ColonyTutorial.STARTER_PENDING):
		var from_course := GameState.story_flags.has(ColonyTutorial.GRADUATED)
		var opening := "course_landing" if from_course else "opening_arrival"
		if not Narrative.has_played(opening):
			if Narrative.is_pending(opening):
				return
			var options := {"on_done": func(_exit: String) -> void:
				GameState.save()
				_maybe_require_first_city.call_deferred()}
			if from_course:
				var reply := String(GameState.story_flags.get("course:lore:graduation", ""))
				if reply in ["first_to_hear", "last_advice"]:
					options["entry"] = opening + "_" + reply
				options["tokens"] = {"world": current_data.planet_name}
				if Narrative.play_colony_story(opening, options):
					return
			elif Narrative.play(opening, options):
				return
	# the opening comes first: the story, the advisor, the handover (playtest 07.11 J)
	if GameState.onboarding_stage != "done" and not GameState.showcase_mode:
		# the panel stays shut through the story; it opens once the City stands
		# (playtest: it was open, then snapped shut when placement began)
		_tuck_panel(GameState.onboarding_stage == "" or GameState.onboarding_stage == "intro")
		_run_onboarding()
		return
	var lead_in := not _mandatory_city
	_mandatory_city = true
	# start with the panel already tucked away (no open-then-slide flicker on a new game)
	var was_open := _panel_open
	if _panel_tween != null and _panel_tween.is_valid():
		_panel_tween.kill()
	_panel_open = false
	_apply_panel_t(0.0)
	_begin_district_placement(city_def)
	# the first City always ends with the planet panel open (playtest 07.11:
	# on a new game it was never open here, so it stayed shut afterwards)
	_reopen_panel_after_place = was_open or not GameState.showcase_mode
	if lead_in and not GameState.showcase_mode:
		if not TutorialSites.uses_fixed_course(current_data) \
				and (ColonyTutorial.placement_assisted() or not ColonyTutorial.uses_start_rules()):
			poi_layer.suggested_sites = _suggest_city_sites(city_def)
			_show_place_hint(city_def)
		if not ColonyTutorial.active():
			_play_capital_lead_in()
		elif not poi_layer.suggested_sites.is_empty():
			var site: Dictionary = poi_layer.suggested_sites[0]
			_focus_on_site(rad_to_deg(site["lon"]), rad_to_deg(site["lat"]), 1.0)

func _choose_tutorial_advisor() -> void:
	if _onboarding_busy or not GameState.active_advisor.is_empty() \
			or (ColonyTutorial.active() and not ColonyTutorial.acknowledged()):
		return
	_onboarding_busy = true
	AdvisorChoice.open(self, func(id: String) -> void:
		for advisor: String in AdvisorChoice.IDS:
			if not GameState.unlocked_advisors.has(advisor):
				GameState.unlocked_advisors.append(advisor)
		GameState.appoint_advisor(id)
		GameState.story_flags.erase(ColonyTutorial.STARTER_ADVISOR)
		Narrative.log_event(Narrative.ui("log.advisor_appointed", {"advisor": GameState._advisor_name(id)}))
		_onboarding_busy = false
		GameState.save())

func _maybe_choose_starter_advisor() -> void:
	if current_data != null and current_data.seed == GameState.home_planet_seed \
			and GameState.story_flags.has(ColonyTutorial.STARTER_ADVISOR) and not Narrative.is_busy():
		_choose_tutorial_advisor()

var _course_scan_opened := false

func _open_course_scan() -> void:
	if _course_scan_opened:
		return
	_course_scan_opened = true
	_frame_zoom(1.65)
	_reveal_panel()
	_build_planet_overview(current_data)

func _open_course_cradle() -> void:
	if current_data != null:
		GameOverlays.open_trait_picker(self, current_data.seed)

var _course_manual: ModalPopup

func _open_course_manual() -> void:
	if is_instance_valid(_course_manual) or ColonyTutorial._noted("manual"):
		return
	_course_manual = preload("res://scripts/ui/narrative/ColonyManual.gd").open(self,
		func() -> void: ColonyTutorial.note("manual"))

func _open_tutorial_district(label: String, capital_panel := false) -> void:
	var poi := _find_poi(current_data, label)
	if poi == null:
		return
	_focus_on_site(poi.lon_deg, poi.lat_deg)
	_reveal_panel()
	if poi.is_city() and not capital_panel:
		ColonyTutorial.note_city_panel()
		_build_city_panel(poi, current_data)
		if ColonyTutorial.is_simulation():
			_rebuild_lens_bar()
	else:
		_build_district_panel(poi, current_data)

func _refresh_colony_course() -> void:
	if ColonyTutorial.is_simulation():
		_on_tutorial_highlight_clear()
		if is_instance_valid(HUDManager.credits_panel):
			HUDManager.credits_panel.close_course_resource_menu()
			HUDManager.credits_panel.refresh_course_hud()
	if _ui_held and not _awaiting_capital(current_data):
		_maybe_require_first_city()
	_rebuild_lens_bar()
	HUDManager._sync_shortcuts()
	if ColonyTutorial.is_simulation() and is_instance_valid(_dd_layer):
		_dd_layer.queue_free()
		_dd_layer = null
		_active_slot_dropdown = null
	_refresh_active_panel()
	_refresh_excavation_sites()

var _course_cam_step := ""
var _course_cam_dir := Vector2.ZERO
var _course_cam_moved := 0.0
var _course_zoomed_in := false
class CourseShade extends Control:
	var opening := Rect2()
	var blocks := false
	var refresh: Callable

	func _process(_delta: float) -> void:
		refresh.call()

	func _has_point(point: Vector2) -> bool:
		return blocks and not opening.has_point(point)

var _course_shade: CourseShade

func _install_course_shade() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 231
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)
	_course_shade = CourseShade.new()
	_course_shade.refresh = _update_course_shade
	_course_shade.mouse_filter = Control.MOUSE_FILTER_STOP
	_course_shade.hide()
	layer.add_child(_course_shade)
	_course_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_course_shade.draw.connect(_draw_course_shade)

func _update_course_shade() -> void:
	if not ColonyTutorial.is_simulation() or Inbox.is_open() or TradePanel.is_open \
			or SkillTreeView.is_open or is_instance_valid(_dd_layer) or _is_placing_site() \
			or ColonyTutorial.step() == "wind_lens_close":
		_course_shade.hide()
		return
	var speech := Narrative.current_scene_id()
	var has_action := speech.is_empty() and ColonyTutorial.acknowledged() and not ColonyTutorial.clock_runs()
	var blocking := has_action and not ColonyTutorial.lens_selected()
	var opening := _course_target_rect(speech) if has_action or not speech.is_empty() else Rect2()
	if not opening.has_area():
		_course_shade.hide()
		return
	opening = _course_shade.get_global_transform_with_canvas().affine_inverse() * opening
	opening = opening.grow(4.0).intersection(Rect2(Vector2.ZERO, _course_shade.size))
	_course_shade.visible = opening.has_area()
	if opening != _course_shade.opening or blocking != _course_shade.blocks:
		_course_shade.opening = opening
		_course_shade.blocks = blocking
		_course_shade.queue_redraw()

static func _course_control_rect(target: Variant) -> Rect2:
	# A rebuilt panel can leave the highlight pointing at a freed control.
	if not is_instance_valid(target):
		return Rect2()
	var control := target as Control
	if control == null or control.is_queued_for_deletion() or not control.is_visible_in_tree():
		return Rect2()
	var rect: Rect2 = control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size)
	var ancestor := control.get_parent() as Control
	while ancestor != null:
		if ancestor.clip_contents:
			var clip: Rect2 = ancestor.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, ancestor.size)
			rect = rect.intersection(clip)
		ancestor = ancestor.get_parent() as Control
	return rect

func _course_resource_rect(id: String) -> Rect2:
	var bar := HUDManager.credits_panel
	if not is_instance_valid(bar):
		return Rect2()
	return _course_control_rect(bar.course_inspection_target(id))

func _course_marker_rect(poi: POIData, capital: bool) -> Rect2:
	if poi == null:
		return Rect2()
	var point: Vector2 = poi_layer.course_marker_position(poi.label, capital)
	if point == Vector2.ZERO:
		return Rect2()
	var radius := 15.0 if capital else 20.0
	var size_half := Vector2(radius, radius)
	return Rect2(point - size_half, size_half * 2.0)

func _course_target_rect(speech: String) -> Rect2:
	var id := ColonyTutorial.step()
	if not speech.is_empty():
		match speech:
			"course:city_marker", "course:capital_marker":
				return _course_marker_rect(ColonyTutorial.host(current_data, "city"), id == "capital_marker")
			"course:result:civilization":
				var type_rect := _course_resource_rect("type")
				var date_rect := _course_resource_rect("calendar")
				return type_rect.merge(date_rect) if type_rect.has_area() and date_rect.has_area() else Rect2()
			"course:result:energy":
				return _course_resource_rect("energy")
			"course:excavation_intro":
				return _course_excavation_rect()
		if speech == "course:" + id:
			return _course_resource_rect(String(ColonyTutorial.INSPECTIONS.get(id, "")))
		return Rect2()
	if id == "excavation_intro":
		return _course_excavation_rect()
	var inspect := String(ColonyTutorial.INSPECTIONS.get(id, ""))
	if inspect != "" and inspect != "bureau":
		return _course_resource_rect(inspect)
	var role := "" if id == "wind_lens_close" else String(ColonyTutorial.LENSES.get(id, "energy"))
	if is_instance_valid(_lens_main) and ColonyTutorial.permits_lens_input(role):
		var lens := _lens_buttons.get(role) as Control
		var button: Control = lens if _lens_menu_open and is_instance_valid(lens) else _lens_main
		var lens_rect := _course_control_rect(button)
		if lens_rect.has_area():
			return lens_rect
	var poi := ColonyTutorial.panel_target(current_data)
	var capital := ColonyTutorial.wants_capital()
	var selected := _city_panel_poi if poi != null and poi.is_city() and not capital else _active_district_poi
	if ColonyTutorial.allows_panel_pick(current_data, poi, capital, poi != selected) \
			and (poi != selected or (ColonyTutorial.LENSES.has(id) and not ColonyTutorial.city_panel_seen()) \
			or id in ["capital_need", "city_need", "residential_need", "remove_need", "energy_need", "city_marker", "capital_marker"]):
		return _course_marker_rect(poi, capital)
	var shortcut: Control
	if ColonyTutorial.allows_ui("inbox"):
		shortcut = NewsFeed.course_notifications_target()
	elif ColonyTutorial.allows_ui("tree"):
		shortcut = HUDManager.course_shortcut("tree")
	elif ColonyTutorial.allows_ui("trade"):
		shortcut = HUDManager.course_shortcut("trade")
	elif ColonyTutorial.allows_ui("companions"):
		shortcut = HUDManager.course_shortcut("companions")
	if is_instance_valid(shortcut):
		return _course_control_rect(shortcut)
	return _course_control_rect(_tut_highlight_node)

func _draw_course_shade() -> void:
	var opening := _course_shade.opening
	var extent := _course_shade.size
	var dim := Color(0.0, 0.0, 0.0, 0.34)
	if _course_shade.blocks:
		_course_shade.draw_rect(Rect2(0.0, 0.0, extent.x, opening.position.y), dim)
		_course_shade.draw_rect(Rect2(0.0, opening.end.y, extent.x, extent.y - opening.end.y), dim)
		_course_shade.draw_rect(Rect2(0.0, opening.position.y, opening.position.x, opening.size.y), dim)
		_course_shade.draw_rect(Rect2(opening.end.x, opening.position.y, extent.x - opening.end.x, opening.size.y), dim)
	_course_shade.draw_rect(opening.grow(4.0), Color(1.0, 0.74, 0.22, 0.18), false, 5.0, true)
	_course_shade.draw_rect(opening, Color(1.0, 0.80, 0.28, 0.95), false, 2.0, true)

func _tick_course_camera() -> void:
	if not ColonyTutorial.is_simulation():
		return
	var step := ColonyTutorial.step()
	if step not in ["turn", "zoom"] or not ColonyTutorial.acknowledged():
		return
	if _panel_open:
		_tuck_panel(true)
	var dir := Vector2(planet_renderer.get_rotation_offset(), planet_renderer.tilt)
	if step != _course_cam_step:
		_course_cam_step = step
		_course_cam_dir = dir
		_course_cam_moved = 0.0
		_course_zoomed_in = false
		if step == "zoom":
			_frame_zoom(ZOOM_MIN)
	if step == "turn":
		var turn := Vector2(angle_difference(_course_cam_dir.x, dir.x), dir.y - _course_cam_dir.y)
		_course_cam_moved += turn.length()
		_course_cam_dir = dir
		if _course_cam_moved >= deg_to_rad(260.0):
			ColonyTutorial.note("turn")
	else:
		var near := minf(pow(ZOOM_STEP, 4.0) * ZOOM_MIN, _zoom_max())
		if not _course_zoomed_in and _zoom >= near * 0.98 and _zoom_target >= near - 0.01:
			_course_zoomed_in = true
		elif _course_zoomed_in and _zoom <= ZOOM_MIN + 0.01 and _zoom_target <= ZOOM_MIN + 0.01:
			ColonyTutorial.note("zoom")

## Closes the planet panel: at once (`snap`, nothing on screen yet) or sliding.
func _tuck_panel(snap: bool) -> void:
	if not _panel_open:
		return
	if not snap:
		_set_panel_open(false)
		return
	if _panel_tween != null and _panel_tween.is_valid():
		_panel_tween.kill()
	_panel_open = false
	_apply_panel_t(0.0)

## Placing the Capital begins (playtest: right after the story it was not clear
## what was going on): the globe eases closer and a hero at the top of the
## screen says what to do (coming in as the panels' rows do), then fades; the
## placement hint stays in the objectives card.
const LEAD_IN_HOLD := 2.6
const LEAD_IN_ZOOM := 1.35
const LEAD_IN_TOP := 64.0   # the hero's top, under the HUD's top bar (px)
func _play_capital_lead_in() -> void:
	if planet_renderer == null:
		return
	var center := planet_renderer.global_position + planet_renderer.size * 0.5
	if not poi_layer.suggested_sites.is_empty():   # turn to the best suggested spot
		var best: Dictionary = poi_layer.suggested_sites[0]
		_focus_on_site(rad_to_deg(float(best["lon"])), rad_to_deg(float(best["lat"])), 1.2)
	_set_zoom_target(maxf(_zoom_target, ZOOM_MIN) * LEAD_IN_ZOOM, center)
	AudioManager.play("poi_ping")
	var layer := CanvasLayer.new()
	layer.layer = 228   # under the news bar (229) and the HUD (230)
	add_child(layer)
	# along the top, centred across
	var wrapper := VBoxContainer.new()
	wrapper.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	wrapper.offset_top = LEAD_IN_TOP
	wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(wrapper)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 6)
	box.custom_minimum_size.x = 760.0   # the title wraps: it needs a width to wrap in
	box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	wrapper.add_child(box)
	var hero := HeroHeader.create("Your first City", "CHOOSE THE SITE OF YOUR CAPITAL")
	box.add_child(hero)
	var help := Label.new()
	help.text = "Gold marks are good spots: much useful land within reach. Click where it should stand." \
		if not poi_layer.suggested_sites.is_empty() else "Move over the land and click where it should stand."
	help.theme_type_variation = &"PopupBody"
	box.add_child(help)
	for n: Node in [box, hero, help] + hero.find_children("*", "Control", true, false):
		(n as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.visible = false
	var tw := create_tween()
	tw.tween_interval(0.25)   # after the zoom has started
	tw.tween_callback(func() -> void:   # a hero: its rows come in as the panels' do
		box.visible = true
		RowReveal.play(box, 2.0, false, &"ui/blink"))
	tw.tween_interval(0.45 + LEAD_IN_HOLD)
	tw.tween_property(box, "modulate:a", 0.0, 0.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_callback(layer.queue_free)

# ── The opening (docs/design/narrative, slice 1) ─────────────────────────────
## On a new game's bare home world, before the first City: the intro scene,
## the choice between the two caretakers, the chosen one's handover; then the
## first City may be placed. Each step is saved (GameState.onboarding_stage), so
## a game closed half-way picks up at the step it was on.
var _onboarding_busy := false
## Before the narrator's first line: the camera moves in on the world, slightly
## (OPENING_ZOOM times closer) and slowly (OPENING_ZOOM_SEC, eased in and out).
const OPENING_ZOOM := 1.12
const OPENING_ZOOM_SEC := 1.5

func _opening_zoom_in(sec: float, factor: float) -> Tween:
	_zoom_anchor = Vector2.INF
	var tw := create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_method(func(z: float) -> void:
		_zoom_target = z
		_zoom = z   # the tween does the easing; no extra lag on top
		_zoom_vel = 0.0
		_apply_zoom(),
		_zoom_target, _zoom_target * factor, sec)
	return tw

func _run_onboarding() -> void:
	if _onboarding_busy:
		return
	match GameState.onboarding_stage:
		"", "intro":
			_onboarding_busy = true
			if Narrative.has_played("opening_intro"):   # read already (a game closed at the choice)
				_onboarding_next("choose")
				return
			# first a slow, slight move in on the world; then the narrator speaks
			# while it keeps turning behind ("look at it for a moment")
			_opening_zoom_in(OPENING_ZOOM_SEC, OPENING_ZOOM).finished.connect(func() -> void:
				var lines := Narrative.scene_lines("opening_arrival")
				lines.append_array(Narrative.scene_lines("legacy_opening_choice"))
				var queued := Narrative.play("opening_arrival", {"id": "opening_intro", "lines": lines, "pause": false,
					"skippable": SettingsManager.tutorial_ever_done,   # seen before: SKIP (10.11)
					"on_done": func(_exit: String) -> void: _onboarding_next("choose")})
				if not queued:
					_onboarding_next("choose"))
		"choose":
			_onboarding_busy = true
			AdvisorChoice.open(self, func(id: String) -> void:
				for a: String in AdvisorChoice.IDS:
					if not GameState.unlocked_advisors.has(a):
						GameState.unlocked_advisors.append(a)
				GameState.appoint_advisor(id)   # bonus on; serves five years from the handover
				var adv_def := CompanionDef.find(id)
				Narrative.log_event(Narrative.ui("log.actor_appointed", {"agent": adv_def.display_name if adv_def != null else id}))
				_onboarding_next("handover"))
		"handover":
			_onboarding_busy = true
			var adv := GameState.active_advisor if GameState.active_advisor != "" else "mother_superior"
			var lines := Narrative.scene_lines("opening_handover", [adv])
			var queued := Narrative.play("opening_handover", {"lines": lines, "pause": false,
				"skippable": SettingsManager.tutorial_ever_done,
				"on_done": func(_exit: String) -> void: _onboarding_next("done")})
			if not queued:
				_onboarding_next("done")

func _onboarding_next(stage: String) -> void:
	_onboarding_busy = false
	GameState.onboarding_stage = stage
	if stage == "done":
		GameState.onboarding_finished.emit()
		_maybe_require_first_city()   # now the first City
	else:
		_run_onboarding()

## A new game's home before its Capital: colonised, solid, no City on the
## ground yet. (Other worlds wait for "Found First Settlement" instead.)
func _awaiting_capital(data: PlanetData) -> bool:
	if data == null or GameState.showcase_mode or data.seed != GameState.home_planet_seed:
		return false
	var pp := GameState.get_planet(data.seed)
	if pp == null or not pp.is_colonized:
		return false
	if PlanetData.get_shader_type(data.planet_type) == PlanetData.ShaderType.GAS:
		return false
	for p: POIData in data.custom_pois:
		if p.is_city() and not p.is_orbital():
			return false
	return true

## A new game opens on the bare planet: the HUD, the news bar and the panel
## arrow stay away while the Capital's site is picked, then fade in once it is
## founded. Tutorial lines and the placement hint still show.
var _ui_held := false
const UI_REVEAL_SEC := 0.8

func _hold_ui() -> void:
	_ui_held = true
	HUDManager.set_game_hud(false)
	if _panel_toggle_btn != null:
		_panel_toggle_btn.visible = false

func _course_research_return_ready() -> bool:
	if not _overlay_restore.is_empty() or _overlay_zoom_hold:
		return false
	if not _panel_open:
		_reveal_panel()
		return false
	var panel := get_node_or_null("SidePanel") as LeftPanel
	return _panel_t >= 0.99 and panel != null and not panel.is_revealing()

var _course_panel_read_step := ""
var _course_panel_read_at := 0

func _course_panel_read(id: String) -> bool:
	if not _course_research_return_ready():
		_course_panel_read_step = ""
		return false
	if _course_panel_read_step != id:
		_course_panel_read_step = id
		_course_panel_read_at = Time.get_ticks_msec()
	return Time.get_ticks_msec() - _course_panel_read_at >= 650

func _release_ui() -> void:
	_ui_held = false
	if not _panel_open and not _is_placing_site() and not GameState.showcase_mode:
		_set_panel_open(true)   # the interface comes in with the planet panel
	HUDManager.fade_in_game_hud(UI_REVEAL_SEC)
	NewsFeed.fade_in(UI_REVEAL_SEC)
	if _panel_toggle_btn != null and not GameState.showcase_mode:
		_panel_toggle_btn.visible = true
		_panel_toggle_btn.modulate.a = 0.0
		create_tween().tween_property(_panel_toggle_btn, "modulate:a", 1.0, UI_REVEAL_SEC) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

## Bakes the exact GPU terrain for CPU lookups, then re-reads everything that was
## sampled from the (inexact) GDScript noise fallback in the meantime.
## Terrain map → resource maps → road graph, each built once per planet.
func _prepare_planet_maps(data: PlanetData) -> void:
	var mode := TerrainMap.mode_for(data)
	if mode >= 0 and not TerrainMap.has_map(data.seed, mode):
		await _bake_terrain_map(data)
	if current_data != data:
		return
	if not ResourceMap.has_map(data.seed):
		await ResourceMap.build(data, self)
	if current_data != data:
		return
	# sample resource tags for districts placed before the maps existed
	for pd: POIData in data.custom_pois:
		if not pd.is_orbital() and pd.manual_position and pd.resource_tags.is_empty():
			pd.resource_tags = ResourceMap.sample(data.seed, deg_to_rad(pd.lon_deg), deg_to_rad(pd.lat_deg))
	# visible features: drawn by the shader, read by the economy (stored per district)
	await FeatureMap.build_async(data, self)
	if current_data != data:
		return
	for pd: POIData in data.custom_pois:
		if not pd.is_orbital() and pd.manual_position:
			pd.site_features = FeatureMap.shares(data, deg_to_rad(pd.lon_deg), deg_to_rad(pd.lat_deg))
	_apply_feature_texture()
	_refresh_excavation_sites()   # a new site's place needs the map
	RoadNetwork.for_planet(data)   # graph builds on a worker thread
	_maps_ready_seed = data.seed
	_roads_dirty = true
	_rebuild_lens_bar()
	_refresh_lens()

## Hands the planet shader its feature grid (FeatureMap) once built.
func _apply_feature_texture() -> void:
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null or current_data == null:
		return
	var tex := FeatureMap.texture(current_data.seed)
	mat.set_shader_parameter("feature_tex", tex)
	mat.set_shader_parameter("feature_on", 1.0 if tex != null else 0.0)
	mat.set_shader_parameter("feature_strength", _feature_strength())
	var rivers := FeatureMap.river_texture(current_data.seed)
	mat.set_shader_parameter("river_tex", rivers)
	mat.set_shader_parameter("river_on", 1.0 if rivers != null else 0.0)
	mat.set_shader_parameter("river_vis", smoothstep(ZOOM_RIVER_START, ZOOM_RIVER_FULL, _zoom))

## Terrain features are painted softly; a role lens brings them out.
const FEATURE_STRENGTH      := 0.5
const FEATURE_STRENGTH_LENS := 0.9

func _feature_strength() -> float:
	return FEATURE_STRENGTH_LENS if _role != "" else FEATURE_STRENGTH

func _bake_terrain_map(data: PlanetData) -> void:
	await TerrainMap.bake(data, self)
	if current_data != data or not TerrainMap.has_map(data.seed, TerrainMap.mode_for(data)):
		return
	for pd: POIData in data.custom_pois:
		if pd.is_orbital() or not pd.manual_position:
			continue
		var t := TerrainSampler.sample(data, deg_to_rad(pd.lon_deg), deg_to_rad(pd.lat_deg))
		pd.terrain = t["terrain"]
		pd.coastal = t["coastal"]
	_refresh_pois(data)   # also resolves auto-placed districts against real terrain
	_refresh_active_panel()

func _clean_custom_pois(data: PlanetData) -> void:
	if data == null or data.custom_pois.is_empty():
		return
	var cleaned: Array[POIData] = []
	for item in data.custom_pois:
		if typeof(item) == TYPE_DICTIONARY:
			var untyped = [item][0]
			var pd := POIData.new()
			pd.lon_deg = float(untyped.get("lon_deg", 0.0))
			pd.lat_deg = float(untyped.get("lat_deg", 0.0))
			pd.label = str(untyped.get("label", ""))
			pd.manual_position = true
			if untyped.has("data") and typeof(untyped["data"]) == TYPE_DICTIONARY:
				var pdata: Dictionary = untyped["data"]
				pd.type_tag = str(pdata.get("type", ""))
				pd.light_intensity = float(pdata.get("light_intensity", 1.0))
				if pd.type_tag == "station":
					pd.poi_type = POIData.POIType.STATION
			cleaned.append(pd)
		elif item is POIData:
			cleaned.append(item as POIData)
	data.custom_pois = cleaned

func _refresh_pois(data: PlanetData) -> void:
	_clean_custom_pois(data)
	poi_layer.clear_pois()
	var pois: Array[Dictionary] = []
	if data.custom_pois.size() > 0:
		var lf := LocationFinder.new(data.seed, data.sea_level,
				data.terrain_roughness, data.continent_scale)
		for pd: POIData in data.custom_pois:
			if pd.is_orbital():
				continue  # orbital districts drawn by OrbitalLayer, not POILayer
			var lon: float
			var lat: float
			if pd.manual_position:
				lon = deg_to_rad(pd.lon_deg)
				lat = deg_to_rad(pd.lat_deg)
			else:
				var pos: Vector2 = lf.find(pd.placement)
				lon = pos.x
				lat = pos.y
				# Store resolved position back so rotation and overview card can use it
				pd.lon_deg = rad_to_deg(lon)
				pd.lat_deg = rad_to_deg(lat)
				# Only lock it in once the real terrain map is available — until then
				# LocationFinder sees the inexact noise fallback and may pick water.
				var map_mode := TerrainMap.mode_for(data)
				pd.manual_position = map_mode < 0 or TerrainMap.has_map(data.seed, map_mode)
			if pd.terrain < 0 and pd.manual_position:
				var t := TerrainSampler.sample(data, lon, lat)
				pd.terrain = t["terrain"]
				pd.coastal = t["coastal"]
			pois.append({
				"lon_deg": rad_to_deg(lon), "lat_deg": rad_to_deg(lat),
				"label": pd.label,
				"data": {
					"poi": pd,   # live state (e.g. construction progress) for the map
					"pp": GameState.get_planet(data.seed),   # live level-up progress
					"name": pd.shown_name(),
					"type": pd.type_tag,
					"is_city": pd.is_city(),
					"light_intensity": pd.light_intensity,
					"night_size": _district_night_size(data, pd.label),
				}
			})

	var pp_poi := GameState.get_planet(data.seed)
	for poi in pois:
		var d: Dictionary = poi["data"].duplicate()
		d["district_level"] = 1
		if pp_poi != null:
			var dp: POIData = d.get("poi")
			d["district_level"] = Leveling.city_level(pp_poi, dp) if dp != null and dp.is_city() \
				else pp_poi.district_levels.get(poi["label"], 1)
			if dp != null and dp.is_city():
				d["capital_level"] = pp_poi.district_levels.get(poi["label"], 1)
		poi_layer.add_poi(poi["lon_deg"], poi["lat_deg"], poi["label"], d)

	_upload_territories(data)
	# After POIs are loaded, sync night sizes so shader glow starts correctly
	_update_poi_night_sizes(data)
	_refresh_poi_lights(data)

## Rebuilds whichever right-panel view is open (district / City, or the planet
## overview) in place, instead of jumping back to the overview.
func _refresh_active_panel() -> void:
	if current_data == null:
		return
	if _city_panel_poi != null and _city_panel_poi in current_data.custom_pois:
		_build_city_panel(_city_panel_poi, current_data)
	elif _orbit_panel_open:
		_build_orbit_panel(current_data)
	elif _active_district_poi != null and _active_district_poi in current_data.custom_pois:
		_build_district_panel(_active_district_poi, current_data)
		if not _active_district_poi.is_orbital():
			_select_district_on_planet(_active_district_poi.label)   # keep its map highlight
	else:
		_build_planet_overview(current_data)

func redraw() -> void:
	var pd := PlanetData.from_seed(randi() % 99999)
	pd.generate_moons(pd.seed)
	_local_system = _make_system(pd)
	_system_solar  = null
	load_planet(pd)

func _setup_material(data: PlanetData) -> void:
	var shader := load(PlanetData.get_shader_path(data.planet_type)) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = shader

	var sz: float = clamp(data.planet_size, 0.2, 2.0)
	var base_radius: float = clamp(0.42 * sz, 0.10, 0.48)
	# scale pixel_count only when planet is large (>1.2) to preserve pixel art feel
	var pcount: float = 140.0
	if sz > 1.2:
		pcount = round(clamp(140.0 * (sz / 1.2), 140.0, 280.0))
	# Carry over the renderer's current spin: load_planet() also runs when a district
	# is placed, and a fresh material at 0 would show a different patch of the globe
	# than the markers (which read the renderer) until the next drag.
	mat.set_shader_parameter("rotation_offset",   planet_renderer.get_rotation_offset())
	mat.set_shader_parameter("planet_radius",     base_radius)
	mat.set_shader_parameter("pixel_count",       pcount)
	mat.set_shader_parameter("seed",              data.seed)
	mat.set_shader_parameter("terrain_roughness", data.terrain_roughness)
	_base_radius      = base_radius * PLANET_VIEW_SCALE
	mat.set_shader_parameter("tilt", planet_renderer.tilt)
	mat.set_shader_parameter("night_shadow", SettingsManager.night_shadow)

	var stype := PlanetData.get_shader_type(data.planet_type)
	match stype:
		PlanetData.ShaderType.ROCKY:
			mat.set_shader_parameter("cloud_speed",        data.cloud_speed)
			mat.set_shader_parameter("cloud_coverage",     data.cloud_coverage)
			mat.set_shader_parameter("has_clouds",         1.0 if data.has_clouds else 0.0)
			mat.set_shader_parameter("atmosphere_density", data.atmosphere_density if data.has_atmosphere else 0.0)
			mat.set_shader_parameter("sea_level",          data.sea_level)
			mat.set_shader_parameter("continent_scale",    data.continent_scale)
			mat.set_shader_parameter("continentality", data.effective_continentality())
			TutorialSites.configure_terrain_shader(mat, data)
			mat.set_shader_parameter("specular_strength",  data.specular_strength)
			mat.set_shader_parameter("city_lights",        data.city_lights)
			var colors := PlanetData.get_colors(data.planet_type)
			for key in colors:
				mat.set_shader_parameter(key, colors[key])
		PlanetData.ShaderType.GAS:
			mat.set_shader_parameter("cloud_speed",        data.cloud_speed)
			mat.set_shader_parameter("atmosphere_density", data.atmosphere_density)
			var colors := PlanetData.get_colors(data.planet_type)
			mat.set_shader_parameter("color_band_a",     colors.get("color_sand",        Vector3(0.72, 0.55, 0.35)))
			mat.set_shader_parameter("color_band_b",     colors.get("color_forest",      Vector3(0.50, 0.32, 0.18)))
			mat.set_shader_parameter("color_storm",      colors.get("color_snow",        Vector3(0.88, 0.82, 0.72)))
			mat.set_shader_parameter("color_atmosphere", colors.get("color_atmosphere",  Vector3(0.72, 0.55, 0.35)))
		PlanetData.ShaderType.MOON:
			var colors := PlanetData.get_colors(data.planet_type)
			mat.set_shader_parameter("color_highland", colors.get("color_mountain",  Vector3(0.62, 0.60, 0.56)))
			mat.set_shader_parameter("color_mare",     colors.get("color_deep_ocean",Vector3(0.22, 0.21, 0.20)))
			mat.set_shader_parameter("color_rim",      colors.get("color_snow",      Vector3(0.78, 0.76, 0.72)))
			mat.set_shader_parameter("color_floor",    colors.get("color_ocean",     Vector3(0.16, 0.15, 0.14)))
		PlanetData.ShaderType.ASTEROID:
			mat.set_shader_parameter("irregularity", data.irregularity)
			mat.set_shader_parameter("elongation",   1.0 + data.irregularity * 0.8)

	planet_renderer.material = mat
	if _planet_px != null:
		_planet_px.material = mat   # same instance: every parameter set reaches the low-res render
	_apply_zoom()
	_refresh_lens()

# ── District territories ──────────────────────────────────────────────────────
# Each surface district owns a pixel region on the globe (district_territory.gdshaderinc).
# It grows with district level and active buildings, and hosts the night lights.

## How many districts the planet shader draws at once (must match MAX_DISTRICTS
## in district_territory.gdshaderinc). Gameplay (roads, neighbours, sizes, hit
## tests) uses every district; only the drawing is capped — to the ones nearest
## the middle of the view, refreshed as the globe turns (_push_shader_districts).
const MAX_TERRITORIES:     int   = 128
const SETTLE_BASE_DEG:     float = TerrainSampler.SETTLE_BASE_DEG
const TERRITORY_WARP:      float = 0.18   # edge raggedness — same as the shader
## Hide district borders while zoomed out (fully visible from ZOOM_BORDER_FULL).
## Non-city districts (markers, labels, arcs) fade in between these zoom levels.
## Closest zoom: small bodies (the Moon) zoom further so their towns get as
## close as Earth's.
func _zoom_max() -> float:
	return minf(ZOOM_MAX * TerrainSampler.body_scale(current_data), 12.0)

## Rivers fade in between these zoom levels.
const ZOOM_RIVER_START:    float = 1.5
const ZOOM_RIVER_FULL:     float = 2.3
const ZOOM_DETAIL_START:   float = 1.3
const ZOOM_DETAIL_FULL:    float = 1.8
## Markers + labels visibility (fades to 0 while H is held).
var _marker_vis_t: float = 1.0
## Roads / sea lanes / ports / ships fade in between these zoom levels.
const ZOOM_ROADS_START:    float = 1.5
const ZOOM_ROADS_FULL:     float = 2.2
const ZOOM_BORDER_START:   float = 1.4
const ZOOM_BORDER_FULL:    float = 2.0
## { n: Vector3 world normal, r: float angular radius } — same order as poi_layer._pois.
var _territories: Array[Dictionary] = []
# Settlements stretch along the roads leaving them — must match the shader include.
const MAX_SPOKES:    int   = 4
const SPOKE_STRETCH: float = 1.6
const SPOKE_SHARP:   float = 12.0
## Settlement growth (Σ building weights) after a road appears for its lobe to fully form.
const SPOKE_GROWTH:  float = 2.0
## Per territory: Array of Vector4(unit tangent xyz in shader-world space, growth w 0..1).
var _spokes: Array = []

## Surface districts that count as neighbours of each other (settlements within
## NEIGHBOR_GAP_DEG). Returns index pairs into the territory / poi_layer order.
func _neighbor_pairs() -> Array[Vector2i]:
	var pairs: Array[Vector2i] = []
	var gap := deg_to_rad(TerrainSampler.NEIGHBOR_GAP_DEG * TerrainSampler.body_scale(current_data))
	for a in _territories.size():
		for b in range(a + 1, _territories.size()):
			var ta: Dictionary = _territories[a]
			var tb: Dictionary = _territories[b]
			var ang := acos(clampf((ta["n"] as Vector3).dot(tb["n"]), -1.0, 1.0))
			if ang <= float(ta["r"]) + float(tb["r"]) + gap:
				pairs.append(Vector2i(a, b))
	return pairs

## Labels of the districts neighbouring `district_label` on the current planet.
func district_neighbors(district_label: String) -> Array[String]:
	var out: Array[String] = []
	var idx := -1
	for i in poi_layer._pois.size():
		if poi_layer._pois[i]["label"] == district_label:
			idx = i
	if idx < 0:
		return out
	for p: Vector2i in _neighbor_pairs():
		if p.x == idx: out.append(poi_layer._pois[p.y]["label"])
		elif p.y == idx: out.append(poi_layer._pois[p.x]["label"])
	return out

## A district built on water (sea districts: platforms, sea-lane endpoints).
static func _is_sea_site(pd: POIData) -> bool:
	return pd.terrain >= 0 and TerrainSampler.is_water(pd.terrain)

## Share of a settlement's pixels lit at night, from its running buildings.
static func _territory_light(active: int) -> float:
	return 0.0 if active <= 0 else clampf(0.3 + float(active) * 0.07, 0.0, 1.0)

static func _lonlat_to_world(lon: float, lat: float) -> Vector3:
	return Vector3(sin(lon) * cos(lat), -sin(lat), cos(lon) * cos(lat))

## Shader slot of each territory (-1 = not drawn this frame) and the reverse.
var _slot_of: PackedInt32Array = PackedInt32Array()
var _slot_terr: PackedInt32Array = PackedInt32Array()
var _shader_view_n := Vector3.ZERO

## World normal at the middle of the view.
func _view_center_n() -> Vector3:
	var hit := _screen_to_lonlat(planet_renderer.global_position + planet_renderer.size * 0.5)
	if not hit["hit"]:
		return Vector3.ZERO
	return _lonlat_to_world(float(hit["lon"]), float(hit["lat"]))

## Sends the territories the shader draws: all of them when they fit, else the
## MAX_TERRITORIES nearest the middle of the view.
func _push_shader_districts() -> void:
	var order: Array = range(_territories.size())
	var vc := _view_center_n()
	_shader_view_n = vc
	if order.size() > MAX_TERRITORIES and vc != Vector3.ZERO:
		order.sort_custom(func(a, b) -> bool:
			return (_territories[a]["n"] as Vector3).dot(vc) > (_territories[b]["n"] as Vector3).dot(vc))
		order = order.slice(0, MAX_TERRITORIES)
	_slot_of = PackedInt32Array()
	_slot_of.resize(_territories.size())
	_slot_of.fill(-1)
	_slot_terr = PackedInt32Array()
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var sea := PackedFloat32Array()
	for ti in order:
		var t: Dictionary = _territories[ti]
		var n: Vector3 = t["n"]
		_slot_of[ti] = _slot_terr.size()
		_slot_terr.append(ti)
		pos.append(Vector4(n.x, n.y, n.z, float(t["r"])))
		col.append(t["col"])
		sea.append(float(t["sea"]))
	var count := pos.size()
	while pos.size() < MAX_TERRITORIES:
		pos.append(Vector4.ZERO)
		col.append(Vector4.ZERO)
		sea.append(0.0)
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("district_pos",   pos)
	mat.set_shader_parameter("district_col",   col)
	mat.set_shader_parameter("district_count", count)
	mat.set_shader_parameter("district_sea",   sea)
	_push_shader_spokes()

func _push_shader_spokes() -> void:
	var buf := PackedVector4Array()
	buf.resize(MAX_TERRITORIES * MAX_SPOKES)
	for slot in _slot_terr.size():
		var ti: int = _slot_terr[slot]
		if ti >= _spokes.size():
			continue
		var list: Array = _spokes[ti]
		for k in mini(list.size(), MAX_SPOKES):
			buf[slot * MAX_SPOKES + k] = list[k]
	var mat := planet_renderer.material as ShaderMaterial
	if mat != null:
		mat.set_shader_parameter("district_spokes", buf)

## Wonder markers use the site saved on the building entry.
func _wonder_sites(data: PlanetData) -> Array:
	var out: Array = []
	var pp := GameState.get_planet(data.seed)
	if pp == null:
		return out
	for b: Dictionary in pp.buildings:
		var def := BuildingDef.find(String(b.get("building_id", "")))
		if def == null or not def.is_wonder:
			continue
		var poi := _find_poi(data, String(b.get("district_id", "")))
		if poi == null or poi.is_orbital():
			continue
		if not b.has("wonder_lon") or not b.has("wonder_lat"):
			# Older entries without a site keep a stable fallback marker.
			var rng := RandomNumberGenerator.new()
			rng.seed = hash(String(b.get("uid", def.building_id)))
			var r := TerrainSampler.territory_radius_deg(data, poi)
			var ang := rng.randf() * TAU
			var d := r * rng.randf_range(0.45, 0.85)   # off the marker, inside the border
			var lat0 := poi.lat_deg
			b["wonder_lat"] = clampf(lat0 + d * sin(ang), -80.0, 80.0)
			b["wonder_lon"] = poi.lon_deg + d * cos(ang) / maxf(cos(deg_to_rad(lat0)), 0.2)
		out.append({"lon": deg_to_rad(float(b["wonder_lon"])), "lat": deg_to_rad(float(b["wonder_lat"])),
			"id": String(b.get("uid", poi.label + ":" + def.building_id)), "name": def.display_name,
			"constructing": b.get("constructing", false)})
	return out

## Territory index → shader slot (-1 when not drawn).
func _shader_slot(ti: int) -> int:
	return _slot_of[ti] if ti >= 0 and ti < _slot_of.size() else -1

func _upload_territories(data: PlanetData) -> void:
	_territories.clear()
	for pd: POIData in data.custom_pois:
		if pd.is_orbital():
			continue
		var n := _lonlat_to_world(deg_to_rad(pd.lon_deg), deg_to_rad(pd.lat_deg))
		var r := deg_to_rad(TerrainSampler.territory_radius_deg(data, pd))
		var c: Color = poi_layer._marker_color(pd.type_tag)
		# Night lights scale with active buildings: none while constructing / empty.
		var light: float = 0.0 if pd.constructing \
			else _territory_light(_district_night_size(data, pd.label))
		_territories.append({"n": n, "r": r, "poi": pd,
			"col": Vector4(c.r, c.g, c.b, light), "sea": 1.0 if _is_sea_site(pd) else 0.0})
	poi_layer.wonders = _wonder_sites(data)
	poi_layer.sites = Excavations.sites_on(data)
	# Neighbour pairs drive the arcs and label merging in POILayer; roads are
	# routed separately (_rebuild_roads).
	var pairs := _neighbor_pairs()
	_store_neighbors(pairs)
	_push_label_clusters(pairs)
	_sync_level_labels(data)
	_roads_dirty = true
	_push_shader_districts()
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null:
		return
	mat.set_shader_parameter("poi_count",      0)

## Connected-component id per territory: districts linked through neighbour
## pairs form one "system".
func _components(pairs: Array[Vector2i]) -> Array[int]:
	var comp: Array[int] = []
	for i in _territories.size():
		comp.append(i)
	var changed := true
	while changed:   # tiny union-find: propagate the smallest index through pairs
		changed = false
		for pr: Vector2i in pairs:
			var m := mini(comp[pr.x], comp[pr.y])
			if comp[pr.x] != m or comp[pr.y] != m:
				comp[pr.x] = m
				comp[pr.y] = m
				changed = true
	return comp

## Routes every road link over the terrain (RoadNetwork) and hands them to POILayer.
## Routes are cached by endpoints, so only new links are routed.
func _rebuild_roads() -> void:
	# The road graph must see the baked terrain — never build it before that.
	if current_data == null or _maps_ready_seed != current_data.seed:
		return
	var net := RoadNetwork.for_planet(current_data)
	if not net.is_ready():
		return   # try again next frame
	_roads_dirty = false
	var out: Array = []
	var routed: Array = []   # { a, b, route } for settlement spokes
	for pr: Vector2i in _road_links():
		var a: POIData = _territories[pr.x]["poi"]
		var b: POIData = _territories[pr.y]["poi"]
		var key := "%.2f,%.2f|%.2f,%.2f" % [a.lon_deg, a.lat_deg, b.lon_deg, b.lat_deg]
		if not _route_cache.has(key):
			_route_cache[key] = net.route(deg_to_rad(a.lon_deg), deg_to_rad(a.lat_deg),
				deg_to_rad(b.lon_deg), deg_to_rad(b.lat_deg),
				_is_sea_site(a), _is_sea_site(b))
			if (_route_cache[key] as Dictionary).is_empty():
				# no road or port-to-port lane found (e.g. no harbour near an inland
				# site): a direct lane keeps the two linked (neighbour rule, income)
				_route_cache[key] = _direct_lane(a, b)
		var r: Dictionary = _route_cache[key]
		if not r.is_empty():
			if not r.has("port_names"):
				r["port_names"] = _port_names(r.get("ports", PackedVector2Array()))
			out.append(r)
			routed.append({"a": pr.x, "b": pr.y, "route": r})
	poi_layer.roads = out
	_set_spokes_from_routes(routed)
	_store_road_relations(routed)

## A straight sea lane between two settlements (great circle), in route format.
static func _direct_lane(a: POIData, b: POIData) -> Dictionary:
	var va := _lonlat_to_world(deg_to_rad(a.lon_deg), deg_to_rad(a.lat_deg))
	var vb := _lonlat_to_world(deg_to_rad(b.lon_deg), deg_to_rad(b.lat_deg))
	var pts := PackedVector2Array()
	const STEPS := 24
	for k in STEPS + 1:
		var v := va.slerp(vb, float(k) / float(STEPS)).normalized()
		pts.append(Vector2(atan2(v.x, v.z), asin(clampf(-v.y, -1.0, 1.0))))
	return {"segments": [{"sea": true, "points": pts}], "ports": PackedVector2Array()}

## Neighbour income runs along roads: two districts are income partners when a
## road links them directly (a road merely passing through a third district
## gives that one nothing). Each partner pays × road weight: the thicker the
## shared road (how many routes run along it), the more — up to ROAD_BONUS_MAX.
const ROAD_BONUS_PER_SHARE := 0.3
const ROAD_BONUS_MAX := 2.0

func _store_road_relations(routed: Array) -> void:
	# land cells (½° grid) → how many routes use them
	var cell_routes := {}
	var route_cells: Array = []
	for rk in routed.size():
		var cells := {}
		var r: Dictionary = routed[rk]["route"]
		for seg: Dictionary in r.get("segments", []):
			if seg.get("sea", false):
				continue
			for pt: Vector2 in seg["points"]:
				cells[Vector2i(roundi(rad_to_deg(pt.x) * 2.0), roundi(rad_to_deg(pt.y) * 2.0))] = true
		route_cells.append(cells)
		for c in cells:
			cell_routes[c] = int(cell_routes.get(c, 0)) + 1
	for t: Dictionary in _territories:
		(t["poi"] as POIData).neighbors = []
		(t["poi"] as POIData).neighbor_weight = {}
	var pairs: Array[Vector2i] = []
	for rk in routed.size():
		var a: POIData = _territories[routed[rk]["a"]]["poi"]
		var b: POIData = _territories[routed[rk]["b"]]["poi"]
		var cells: Dictionary = route_cells[rk]
		var thick := 1.0
		if not cells.is_empty():
			var sum := 0.0
			for c in cells:
				sum += float(cell_routes[c])
			thick = sum / float(cells.size())
		var w := clampf(1.0 + ROAD_BONUS_PER_SHARE * (thick - 1.0), 1.0, ROAD_BONUS_MAX)
		for pr: Array in [[a, b], [b, a]]:
			var me: POIData = pr[0]
			var other: POIData = pr[1]
			if not me.neighbors.has(other.label):
				me.neighbors.append(other.label)
			me.neighbor_weight[other.label] = snappedf(w, 0.01)
		pairs.append(Vector2i(mini(routed[rk]["a"], routed[rk]["b"]), maxi(routed[rk]["a"], routed[rk]["b"])))
	poi_layer.income_pairs = pairs

## Each port is named after the nearest district ("Port Capital").
func _port_names(ports: PackedVector2Array) -> PackedStringArray:
	var names := PackedStringArray()
	for pt: Vector2 in ports:
		var n := _lonlat_to_world(pt.x, pt.y)
		var best := INF
		var best_label := ""
		for t: Dictionary in _territories:
			var d := acos(clampf(n.dot(t["n"]), -1.0, 1.0))
			if d < best:
				best = d
				best_label = (t["poi"] as POIData).label
		names.append(best_label)
	return names

## Road network: every pair of neighbouring districts, plus — so everything
## stays connected — inside each City a minimum spanning tree over the City and
## its districts; between cities, a direct road / sea lane for every pair.
## Returns territory index pairs.
func _road_links() -> Array[Vector2i]:
	var links: Array[Vector2i] = []
	var groups := {}   # city territory index -> Array[int]
	for i in _territories.size():
		var c := _city_index_of(i)
		if c < 0:
			continue
		if not groups.has(c):
			groups[c] = []
		groups[c].append(i)
	for c in groups:
		links.append_array(_mst(groups[c]))
	if ColonyTutorial.active():
		for i in _territories.size():
			var poi: POIData = _territories[i]["poi"]
			var parent := _city_index_of(i)
			if parent < 0 or parent == i or poi.type_tag not in ["residential", "generator"]:
				continue
			var pair := Vector2i(parent, i)
			if not links.has(pair) and not links.has(Vector2i(i, parent)):
				links.append(pair)
	# every pair of cities gets its own road / sea lane — port to port, not
	# hopping through a third city
	var cities: Array = groups.keys()
	for i in cities.size():
		for j in range(i + 1, cities.size()):
			links.append(Vector2i(int(cities[i]), int(cities[j])))
	# every pair of neighbouring districts gets its own road as well
	var seen := {}
	for l: Vector2i in links:
		seen[Vector2i(mini(l.x, l.y), maxi(l.x, l.y))] = true
	for pr: Vector2i in _neighbor_pairs():
		var key := Vector2i(mini(pr.x, pr.y), maxi(pr.x, pr.y))
		if not seen.has(key):
			seen[key] = true
			links.append(pr)
	return links

## Prim's minimum spanning tree over territory indices, by surface distance.
func _mst(nodes: Array) -> Array[Vector2i]:
	var links: Array[Vector2i] = []
	if nodes.size() < 2:
		return links
	var in_tree := {nodes[0]: true}
	while in_tree.size() < nodes.size():
		var best := Vector2i(-1, -1)
		var best_d := INF
		for a: int in in_tree:
			for b: int in nodes:
				if in_tree.has(b):
					continue
				var d := acos(clampf((_territories[a]["n"] as Vector3).dot(_territories[b]["n"]), -1.0, 1.0))
				if d < best_d:
					best_d = d
					best = Vector2i(a, b)
		in_tree[best.y] = true
		links.append(best)
	return links

## Mirrors pp.district_levels (raised by hand with population) onto the map labels.
func _sync_level_labels(data: PlanetData) -> void:
	var pp := GameState.get_planet(data.seed)
	if pp == null:
		return
	for i in mini(_territories.size(), poi_layer._pois.size()):
		var pd: POIData = _territories[i]["poi"]
		poi_layer._pois[i]["data"]["district_level"] = Leveling.city_level(pp, pd) if pd.is_city() \
			else pp.district_levels.get(pd.label, 1)
		if pd.is_city():
			poi_layer._pois[i]["data"]["capital_level"] = pp.district_levels.get(pd.label, 1)

## Writes each district's neighbours (ids) onto its POIData — neighbour income
## (drawn as roads; the economy uses real km, see Location.gd) — and gives POILayer the
## income links to draw on hover: map neighbours, plus City ↔ its districts,
## each tinted by what the receiving district gets.
func _store_neighbors(pairs: Array[Vector2i]) -> void:
	var lists: Array = []
	for i in _territories.size():
		lists.append([])
	for pr: Vector2i in pairs:
		lists[pr.x].append((_territories[pr.y]["poi"] as POIData).label)
		lists[pr.y].append((_territories[pr.x]["poi"] as POIData).label)
	var links: Array[Vector2i] = pairs.duplicate()
	for i in _territories.size():
		var c := _city_index_of(i)
		if c >= 0 and c != i and not pairs.has(Vector2i(mini(i, c), maxi(i, c))):
			links.append(Vector2i(mini(i, c), maxi(i, c)))
	if poi_layer.income_pairs.is_empty():
		poi_layer.income_pairs = links   # until the roads are routed
	poi_layer.income_tint = _income_tint

## Colour of the income `receiver` gets from `giver` (indices into the territory
## order): the resource's colour, or a dim grey when it gets nothing from it.
func _income_tint(receiver: int, giver: int) -> Color:
	if receiver < 0 or giver < 0 or receiver >= _territories.size() or giver >= _territories.size():
		return Color(0.55, 0.60, 0.70)
	var rp: POIData = _territories[receiver]["poi"]
	var gp: POIData = _territories[giver]["poi"]
	var rdef := ProductionManager.district_def(rp)
	var gets: Dictionary = rdef.income_from(gp.type_tag) if rdef != null else {}
	if gets.is_empty():
		return Color(0.55, 0.60, 0.70, 0.7)
	return Economy.color_of(gets.keys()[0])

## Tells POILayer which districts are neighbours (cluster id) and how big they
## are, so zoomed out it can show one label per crowded cluster.
func _push_label_clusters(pairs: Array[Vector2i]) -> void:
	var cluster := _components(pairs)
	# Alt overlay arcs: every district flows to the City it belongs to
	var city_links: Array[Vector2i] = []
	for i in _territories.size():
		var c := _city_index_of(i)
		if c >= 0 and c != i:
			city_links.append(Vector2i(i, c))
	poi_layer.links = city_links
	poi_layer.neighbor_pairs = pairs
	for i in mini(poi_layer._pois.size(), _territories.size()):
		poi_layer._pois[i]["data"]["cluster"] = cluster[i]
		poi_layer._pois[i]["data"]["size"]    = _territories[i]["r"]

## Which territory owns a surface point (index into poi_layer._pois), or -1:
## the closest-reaching district (borders split overlaps evenly). Mirrors
## district_owner() in district_territory.gdshaderinc.
func _territory_owner(lon: float, lat: float) -> int:
	if _territories.is_empty() or current_data == null:
		return -1
	var rn := _lonlat_to_world(lon, lat)
	var own := _territory_owner_raw(rn)
	if own < 0:
		return -1
	# drop exclaves — mirrors district_owner() in the shader include
	const EXCLAVE_CHECKS := 6
	var c: Vector3 = _territories[own]["n"]
	for k in range(1, EXCLAVE_CHECKS + 1):
		var t := float(k) / float(EXCLAVE_CHECKS + 1)
		if _territory_owner_raw(c.lerp(rn, t).normalized()) != own:
			return -1
	return own

func _territory_owner_raw(rn: Vector3) -> int:
	var ll := Vector2(atan2(rn.x, rn.z), asin(clampf(-rn.y, -1.0, 1.0)))
	var lon := ll.x
	var lat := ll.y
	var w := TerrainMap.warp(current_data.seed, lon, lat)
	if is_nan(w):
		w = PlanetNoise.noise3(rn * 22.0, current_data.seed)
	var warp := w * TERRITORY_WARP
	var best := 2.0
	var own := -1
	for i in _territories.size():
		var t: Dictionary = _territories[i]
		var ang := acos(clampf(rn.dot(t["n"]), -1.0, 1.0))
		var score: float = ang / maxf(float(t["r"]) * _spoke_stretch(i, rn), 0.0001) + warp
		if score < best:
			best = score
			own = i
	return own if best < 1.0 else -1

## Mirrors spoke_stretch() in district_territory.gdshaderinc.
func _spoke_stretch(i: int, rn: Vector3) -> float:
	if i >= _spokes.size():
		return 1.0
	var c: Vector3 = _territories[i]["n"]
	var t := rn - c * rn.dot(c)
	if t.length() < 0.00001:
		return 1.0
	t = t.normalized()
	var best := 0.0
	for s: Vector4 in _spokes[i]:
		best = maxf(best, s.w * pow(maxf(t.dot(Vector3(s.x, s.y, s.z)), 0.0), SPOKE_SHARP))
	return 1.0 + SPOKE_STRETCH * best

## Records which way each route leaves its two districts and uploads the spokes.
func _set_spokes_from_routes(routed: Array) -> void:
	_spokes.clear()
	for i in _territories.size():
		_spokes.append([])
	for item: Dictionary in routed:
		# Settlements only stretch along the land road leaving them — never out
		# over a sea lane (a city can't grow onto the water toward its port).
		var segs: Array = item["route"].get("segments", [])
		if segs.is_empty():
			continue
		if not segs[0].get("sea", false):
			_add_spoke(item["a"], segs[0]["points"], false, item["b"])
		if not segs[segs.size() - 1].get("sea", false):
			_add_spoke(item["b"], segs[segs.size() - 1]["points"], true, item["a"])
	_push_shader_spokes()

## Direction the route leaves territory i: toward the first route point a bit
## beyond the settlement edge. Its strength is how much the district has grown
## since this road first appeared (recorded in POIData.spoke_birth).
func _add_spoke(i: int, pts: PackedVector2Array, from_end: bool, other: int) -> void:
	if i < 0 or i >= _territories.size() or (_spokes[i] as Array).size() >= MAX_SPOKES:
		return
	var c: Vector3 = _territories[i]["n"]
	var reach := maxf(float(_territories[i]["r"]) * 1.5, 0.02)
	var target := Vector3.ZERO
	var count := pts.size()
	if count < 2:
		return
	var leaves := false
	for k in count:
		var pt := pts[count - 1 - k] if from_end else pts[k]
		var w := _lonlat_to_world(pt.x, pt.y)
		target = w
		if acos(clampf(w.dot(c), -1.0, 1.0)) >= reach:
			leaves = true
			break
	if not leaves:
		return   # the land road ends (at a port) before leaving the settlement
	var t := target - c * target.dot(c)
	if t.length() <= 0.00001:
		return
	var pd: POIData = _territories[i]["poi"]
	var other_label: String = (_territories[other]["poi"] as POIData).label if other >= 0 else ""
	var size_now := TerrainSampler.settlement_size(current_data, pd)
	if not pd.spoke_birth.has(other_label):
		pd.spoke_birth[other_label] = size_now
	var grown := clampf((size_now - float(pd.spoke_birth[other_label])) / SPOKE_GROWTH, 0.0, 1.0)
	var d := t.normalized()
	(_spokes[i] as Array).append(Vector4(d.x, d.y, d.z, grown))

func _territory_at_screen(global_pos: Vector2) -> int:
	if not _is_over_planet_area(global_pos):
		return -1
	var hit := _screen_to_lonlat(global_pos)
	if not hit["hit"]:
		return -1
	var own := _territory_owner(hit["lon"], hit["lat"])
	# zoomed out, districts are hidden — only cities can be hovered / clicked
	if own >= 0 and poi_layer.detail < 0.5 and not (_territories[own]["poi"] as POIData).is_city():
		return -1
	return own

func _refresh_poi_lights(data: PlanetData) -> void:
	if current_data == null or current_data.seed != data.seed:
		return
	_upload_territories(data)

func _update_panel(data: PlanetData) -> void:
	_set_planet_hero(data)
	_build_system_panel()

# ── Hero header (scenes/ui/components/HeroHeader.tscn in PlanetaryView.tscn) ──
## Tags are HeroTag nodes under SidePanel/Layout/PanelContent/Tags/Tags; this fills
## them in order and hides the rest. Each item: [text, HeroTag.Tone, tooltip].
## Puts `row` above the panel's hero (name) for as long as `owner_root` lives.
func _mount_above_hero(row: Control, owner_root: Control) -> void:
	var hero := get_node_or_null("SidePanel/Layout/PanelContent/Hero")
	if hero == null:
		owner_root.add_child(row)
		owner_root.move_child(row, 0)
		return
	hero.get_parent().add_child(row)
	hero.get_parent().move_child(row, hero.get_index())
	owner_root.tree_exiting.connect(row.queue_free)

func _set_hero(caption: String, title: String, items: Array) -> void:
	var hero := get_node_or_null("SidePanel/Layout/PanelContent/Hero") as HeroHeader
	if hero == null:
		return
	hero.caption = caption
	hero.title = title.to_upper()
	var tags: Array[HeroTag] = []
	var bar := get_node_or_null("SidePanel/Layout/PanelContent/Tags/Tags")
	if bar != null:
		for c in bar.get_children():
			if c is HeroTag:
				tags.append(c)
	for i in tags.size():
		var t := tags[i]
		t.visible = i < items.size()
		if t.visible:
			t.text = String(items[i][0])
			t.tone = int(items[i][1]) as HeroTag.Tone
			t.tip = String(items[i][2]) if items[i].size() > 2 else ""
	# no tags → no empty tag row (its separator showed as a stray bar); left as
	# is while an overlay (Trade) covers the panel's content
	var tag_row := get_node_or_null("SidePanel/Layout/PanelContent/Tags") as CanvasItem
	if tag_row != null and ($SidePanel as LeftPanel).overlay() == null:
		tag_row.visible = not items.is_empty()

const PLANET_TYPE_NAMES := ["Terran", "Arid", "Ice", "Volcanic", "Barren", "Gas Giant", "Moon", "Asteroid"]

## Planet: size, atmosphere and the planet's modifiers (green good, red bad).
func _set_planet_hero(data: PlanetData) -> void:
	if data == null:
		return
	var pp := GameState.get_planet(data.seed)
	# the hero row keeps size and atmosphere; the traits have their own slot
	# row on the planet page (playtest 31.10)
	var items: Array = []
	for t: Array in _planet_tag_items(data).slice(0, 2):
		items.append([t[0], t[1], t[2]])
	var caption: String = PLANET_TYPE_NAMES[data.planet_type]
	if pp.is_colonized:
		caption = Narrative.ui("course.planet_level", {"planet": caption, "level": pp.level})
	_set_hero(caption, data.planet_name, items)

var _name_form_overlay: Control = null

func _show_district_name_form_modal(data: PlanetData, def: DistrictDef) -> void:
	if _name_form_overlay != null and is_instance_valid(_name_form_overlay):
		_name_form_overlay.queue_free()
		_name_form_overlay = null

	var panel_content := $SidePanel/Layout/PanelContent

	var overlay := PanelContainer.new()
	overlay.add_theme_stylebox_override("panel", _make_hud_style(Color(0.06, 0.08, 0.17, 0.98), 8))
	overlay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	overlay.z_index = 20

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	overlay.add_child(vbox)

	# Header row: icon + type name + close
	var header := HBoxContainer.new()
	var type_lbl := Label.new()
	type_lbl.text = "%s  %s" % [def.icon, def.display_name]
	_apply_orbitron(type_lbl, 10)
	type_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	type_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(type_lbl)
	var close_btn := IconButton.create("", "close", IconButton.Variant.NEGATIVE)
	close_btn.pressed.connect(func() -> void:
		overlay.queue_free()
		_name_form_overlay = null)
	header.add_child(close_btn)
	vbox.add_child(header)

	var desc_lbl := Label.new()
	desc_lbl.text = def.description
	_apply_orbitron(desc_lbl, 8)
	desc_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD
	desc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(desc_lbl)

	# Cost row
	var cost: float = DistrictDef.placement_cost(def, data)
	var cost_row := HBoxContainer.new()
	var cost_icon := Label.new()
	cost_icon.text = "Cost"
	_apply_orbitron(cost_icon, 9)
	cost_icon.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke"))
	cost_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cost_row.add_child(cost_icon)
	var cost_lbl := Label.new()
	cost_lbl.text = HUDManager.fmt_credits(cost) + " cr"
	_apply_orbitron(cost_lbl, 9)
	cost_lbl.add_theme_color_override("font_color",
		UIStyle.color(&"good") if GameState.credits >= cost else UIStyle.color(&"bad"))
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cost_row.add_child(cost_lbl)
	vbox.add_child(cost_row)

	var name_edit := LineEdit.new()
	name_edit.text             = def.suggest_name(data)
	name_edit.placeholder_text = "District name..."
	name_edit.custom_minimum_size = Vector2(0, 28)
	_apply_orbitron(name_edit, 10)
	vbox.add_child(name_edit)

	var confirm := IconButton.create("PLACE DISTRICT", "district", IconButton.Variant.POSITIVE)
	_live_enable(confirm, func() -> bool: return GameState.credits >= cost)
	var cap_def  := def
	var cap_data := data
	var cap_cost := cost
	confirm.pressed.connect(func() -> void:
		if not GameState.spend_credits(cap_cost):
			return
		var lbl: String = name_edit.text.strip_edges()
		if lbl.is_empty(): lbl = cap_def.display_name
		if is_instance_valid(overlay):
			overlay.queue_free()
		_name_form_overlay = null
		_spawn_district(cap_data, lbl, cap_def))
	vbox.add_child(confirm)

	panel_content.add_child(overlay)
	_name_form_overlay = overlay
	name_edit.grab_focus()

## `site` = Vector2(lon_rad, lat_rad) picked by the player; INF = auto-place.
func _spawn_district(data: PlanetData, lbl: String, def: DistrictDef, site: Vector2 = Vector2.INF,
		parent_city: String = "") -> void:
	var poi          := POIData.new()
	# the price at this moment is what was just paid for it (refund ledger)
	poi.paid_credits = DistrictDef.placement_cost(def, data, "" if def.is_system_anchor() else parent_city)
	poi.paid_materials = DistrictDef.placement_materials(def, data).duplicate()
	if SessionPrep.free_district(def, data):
		GameState.story_flags.erase(SessionPrep.FREE_DISTRICT)   # used up
	if def.is_system_anchor():
		SessionPrep.note_city(data)   # a City on a red / ice world opens that start
	poi.label        = POIData.make_key(data)   # internal id; `lbl` is the shown name
	poi.display_name = lbl
	poi.parent_city  = "" if def.is_system_anchor() else parent_city
	poi.poi_type     = def.to_poi_type()
	poi.type_tag     = DistrictDef.Type.keys()[def.id].to_lower()
	poi.placement    = def.placement
	poi.constructing = true
	poi.construct_progress = 0.0
	poi.construct_duration = def.construction_duration

	if def.is_orbital:
		# the refund ledger: the district keeps its own price, each prefab
		# building its own (Settlement refunds them separately)
		poi.paid_credits = def.base_cost
		poi.paid_materials = {}
		var rng := RandomNumberGenerator.new()
		rng.seed = data.seed ^ 0xC4F3A1
		poi.orbit_angle       = rng.randf_range(0.0, TAU)
		poi.orbit_speed       = 0.01
		poi.orbit_inclination = rng.randf_range(0.35, 1.1)
		poi.orbit_node        = rng.randf_range(0.0, TAU)
		poi.orbit_radius      = 1.06
		poi.light_intensity   = 0.0
		poi.manual_position   = true
		# Pick a surface district as the launch pad (prefer Capital, else first surface POI)
		var surface_pois_launch: Array[POIData] = []
		for p: POIData in data.custom_pois:
			if not p.is_orbital() and not p.constructing:
				surface_pois_launch.append(p)
		var launch_poi: POIData = null
		for p: POIData in surface_pois_launch:
			if p.is_city():
				launch_poi = p; break
		if launch_poi == null and not surface_pois_launch.is_empty():
			launch_poi = surface_pois_launch[0]
		# Rotate planet to face the launch pad, then start rocket
		if launch_poi != null:
			_rotate_to_lon(launch_poi.lon_deg, 0.5)
		AudioManager.play("construct")
		AchievementManager.notify_trigger(AchievementDef.Trigger.FIRST_DISTRICT)
		AchievementManager.notify_trigger(AchievementDef.Trigger.FIRST_ORBITAL)
		# Built like any district (ProductionManager ticks it), a little longer;
		# the rocket animation follows its progress (_play_rocket_animation)
		poi.construct_duration = def.construction_duration * ORBIT_BUILD_TIME_MULT
		# Add immediately so panel shows "Constructing"; OrbitalLayer skips constructing=true pois
		data.custom_pois.append(poi)
		# its prefab buildings, paid with it, start building now — so a save
		# taken while the rocket flies keeps them
		GameState.get_planet(data.seed).place_prefab(poi, def)
		_play_rocket_animation(data.seed, launch_poi, func() -> void:
			# ProductionManager may have finished it first (and played the sound)
			if poi.constructing and current_data != null and current_data.seed == data.seed:
				AudioManager.construction_done()
			poi.constructing = false
			poi.construct_progress = 1.0
			GameState.planet_progress_changed.emit(data.seed),
			"", "Pioneer", "station", {}, "", "", "", 0, false, [], poi)
		load_planet(data)
	else:
		poi.light_intensity = 2.0 if def.is_system_anchor() else 1.0
		var pos := site
		if not pos.is_finite():
			# Pre-seed LocationFinder with existing district positions so new ones spread out.
			var lf := LocationFinder.new(
				data.seed ^ (data.custom_pois.size() * 0xBEEF),
				data.sea_level, data.terrain_roughness, data.continent_scale)
			for existing: POIData in data.custom_pois:
				if existing.manual_position:
					var lon := deg_to_rad(existing.lon_deg)
					lf._used_lons.append(lon)
					if existing.poi_type == def.to_poi_type():
						lf._used_lons.append(fposmod(lon + deg_to_rad(5.0), TAU))
			pos = lf.find(def.placement)
		poi.lon_deg = rad_to_deg(pos.x)
		poi.lat_deg = rad_to_deg(pos.y)
		poi.manual_position = true
		var t := TerrainSampler.sample(data, pos.x, pos.y)
		poi.terrain = t["terrain"]
		poi.coastal = t["coastal"]
		poi.resource_tags = ResourceMap.sample(data.seed, pos.x, pos.y)
		poi.site_features = FeatureMap.shares(data, pos.x, pos.y)
		AudioManager.play("construct")
		AchievementManager.notify_trigger(AchievementDef.Trigger.FIRST_DISTRICT)
		data.custom_pois.append(poi)
		GameState.district_placed.emit(data.seed, def.id)
		load_planet(data)

func _apply_orbitron(node: CanvasItem, font_px: int) -> void:
	if _orbitron == null:
		return
	node.add_theme_font_override("font", _orbitron)
	node.add_theme_font_size_override("font_size", font_px)

# ── Details Panel ─────────────────────────────────────────────────────────────

func _build_details_panel(_data: PlanetData) -> void:
	if _details_panel and is_instance_valid(_details_panel):
		_details_panel.queue_free()
		_details_panel = null

	var container: Control = planet_renderer.get_parent()

	# Root wrapper — freed as one unit via _details_panel
	var root := Control.new()
	root.mouse_filter    = Control.MOUSE_FILTER_IGNORE
	root.z_as_relative   = false
	root.z_index         = 200
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	container.add_child(root)
	_details_panel = root

	if not ProductionManager.building_progress_changed.is_connected(_on_production_update):
		ProductionManager.building_progress_changed.connect(_on_production_update)
	if not ProductionManager.resource_produced.is_connected(_on_resource_produced):
		ProductionManager.resource_produced.connect(_on_resource_produced)


## Panel look from the theme (PanelContainer/panel); `col` keeps only its alpha,
## `radius` is ignored — edit the look in voidle_theme.tres.
func _make_hud_style(col: Color, _radius: int) -> StyleBoxFlat:
	var s := UIStyle.box(&"PanelContainer").duplicate() as StyleBoxFlat
	s.bg_color = Color(UIStyle.color(&"panel_bg"), col.a)
	return s

func _details_row(parent: VBoxContainer, label: String, value: String,
		val_color: Color = Color(0.85, 0.90, 1.0)) -> HBoxContainer:
	var hbox := HBoxContainer.new()
	var lbl := Label.new()
	lbl.text = label
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_orbitron(lbl, 9)
	lbl.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
	var val := Label.new()
	val.text = value
	_apply_orbitron(val, 9)
	val.add_theme_color_override("font_color", val_color)
	hbox.add_child(lbl)
	hbox.add_child(val)
	parent.add_child(hbox)
	return hbox

## ItemPanel look with the rarity colour as its edge (mineral cells and cards).
func _rarity_card_style(rarity_col: Color) -> StyleBoxFlat:
	var s := UIStyle.box(&"ItemPanel").duplicate() as StyleBoxFlat
	s.border_color = rarity_col
	s.set_border_width_all(1)
	return s

## Vivid rarity-based border color (hue = rarity, always max sat/brightness).
func _rarity_border_color(rarity: int) -> Color:
	var r: float = clampf(float(rarity - 1) / 14.0, 0.0, 1.0)
	var hue: float
	if r < 0.33:
		hue = lerp(0.60, 0.35, r / 0.33)
	elif r < 0.66:
		hue = lerp(0.35, 0.78, (r - 0.33) / 0.33)
	else:
		hue = lerp(0.78, 0.12, (r - 0.66) / 0.34)
	return Color.from_hsv(hue, 0.88, 1.00)

## Format large numbers with K / M / B suffix.
func _fmt_amount(n: float) -> String:
	if n >= 1_000_000_000.0:
		return "%.1fB" % (n / 1_000_000_000.0)
	elif n >= 1_000_000.0:
		return "%.1fM" % (n / 1_000_000.0)
	elif n >= 1_000.0:
		return "%.1fK" % (n / 1_000.0)
	return "%.0f" % n

## Item-style resource card. Rarity = thick left border color. Tier = icon shape.
## show_count=false → compact square chip (discovery grid, no amount).
## show_count=true  → full-width card: icon left, formatted count right, no name label.
func _mineral_icon_cell(rd: ResourceData, show_count: bool, stored: float = 0.0) -> PanelContainer:
	var rarity_col := _rarity_border_color(rd.rarity)

	var cell := PanelContainer.new()
	cell.add_theme_stylebox_override("panel", _rarity_card_style(rarity_col))
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	if show_count:
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var inner := HBoxContainer.new()
	inner.add_theme_constant_override("separation", 5)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cell.add_child(inner)

	var tex       := MineralIcon.make(rd.tier, rd.display_color)
	var icon_rect := TextureRect.new()
	icon_rect.texture             = tex
	icon_rect.custom_minimum_size = Vector2(18, 18)
	icon_rect.stretch_mode        = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_rect.texture_filter      = CanvasItem.TEXTURE_FILTER_NEAREST
	icon_rect.mouse_filter        = Control.MOUSE_FILTER_IGNORE
	inner.add_child(icon_rect)

	if show_count:
		var spacer := Control.new()
		spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(spacer)

		var count_lbl := Label.new()
		count_lbl.text = _fmt_amount(stored)
		_apply_orbitron(count_lbl, 9)
		count_lbl.add_theme_color_override("font_color",
			UIStyle.color(&"text_bright") if stored > 0.0 else UIStyle.color(&"text_muted"))
		count_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(count_lbl)

	var tip_body := "R%d  //  %s" % [rd.rarity, _tier_text(rd)]
	cell.mouse_entered.connect(func() -> void:
		TooltipManager.show_tip(rd.unique_name, tip_body))
	cell.mouse_exited.connect(func() -> void:
		TooltipManager.hide_tip())

	return cell

## Square grid card: icon top, count bottom, fixed width. Used in resource grid.
## "Raw" for tier-1 minerals (what players dig up), else "T2 Ingot" etc.
static func _tier_text(rd: ResourceData) -> String:
	if rd.tier <= 1:
		return "Raw"
	return "T%d %s" % [rd.tier, ResourceData.TIER_SUFFIXES[clampi(rd.tier - 1, 0, ResourceData.TIER_SUFFIXES.size() - 1)]]

func _mineral_grid_card(rd: ResourceData, stored: float, show_count: bool, sub_label: String = "", pp: PlanetProgress = null) -> PanelContainer:
	var rarity_col := _rarity_border_color(rd.rarity)

	var card := PanelContainer.new()
	var s := _rarity_card_style(rarity_col)   # its edge lights up on hover
	card.add_theme_stylebox_override("panel", s)
	card.custom_minimum_size = Vector2(44, 44) if not show_count else Vector2(52, 0)
	card.mouse_filter = Control.MOUSE_FILTER_STOP

	var tex       := MineralIcon.make(rd.tier, rd.display_color)
	var icon_rect := TextureRect.new()
	icon_rect.texture   = tex
	icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

	if show_count:
		var vbox := VBoxContainer.new()
		vbox.add_theme_constant_override("separation", 3)
		vbox.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(vbox)

		icon_rect.custom_minimum_size   = Vector2(28, 28)
		icon_rect.stretch_mode          = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_rect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vbox.add_child(icon_rect)

		var count_lbl := Label.new()
		count_lbl.text = _fmt_amount(stored)
		count_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_apply_orbitron(count_lbl, 10)
		count_lbl.add_theme_color_override("font_color",
			UIStyle.color(&"text_bright") if stored > 0.0 else UIStyle.color(&"text_muted"))
		count_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(count_lbl)
	else:
		var vbox2 := VBoxContainer.new()
		vbox2.add_theme_constant_override("separation", 2)
		vbox2.alignment = BoxContainer.ALIGNMENT_CENTER
		vbox2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(vbox2)

		icon_rect.custom_minimum_size   = Vector2(32, 32)
		icon_rect.stretch_mode          = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon_rect.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vbox2.add_child(icon_rect)

		if sub_label != "":
			var sl := Label.new()
			sl.text = sub_label
			sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_apply_orbitron(sl, 7)
			sl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
			sl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			vbox2.add_child(sl)

	# Hover juice: scale up + yellow border highlight, z_index brings to front
	card.mouse_entered.connect(func() -> void:
		AudioManager.play("hover")
		card.z_index = 10
		card.pivot_offset = card.size * 0.5
		var tw := card.create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(card, "scale", Vector2(1.10, 1.10), 0.12)
		s.border_color = UIStyle.color(&"neutral_stroke"))
	card.mouse_exited.connect(func() -> void:
		card.z_index = 0
		card.pivot_offset = card.size * 0.5
		var tw := card.create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(card, "scale", Vector2(1.0, 1.0), 0.10)
		s.border_color = rarity_col)

	var cap_rd := rd
	var cap_pp := pp
	card.mouse_entered.connect(func() -> void:
		var header := "R%d  //  %s" % [cap_rd.rarity, _tier_text(cap_rd)]
		var rid    := cap_rd.resource_id()
		if cap_pp == null:
			TooltipManager.show_tip(cap_rd.unique_name, header)
			return
		# Compute per-building income / expense for this resource
		var income_lines: Array[String] = []
		var expense_lines: Array[String] = []
		var net: float = 0.0
		var raw_here: Dictionary = GameState.get_body_resources(cap_pp.planet_seed).resources
		for entry: Dictionary in cap_pp.buildings:
			if entry.get("constructing", false): continue
			var def := BuildingDef.find(entry.get("building_id", ""))
			if def == null: continue
			var amt: int     = entry.get("amount", 1)
			var cyc := "   " + _cycle_bb(ProductionManager.building_cycle_sec(def))
			# Producer: mines split their raw output over the planet's raw resources
			if def.outputs.has(Economy.RAW) and raw_here.has(rid):
				var got: float = ProductionManager.output_per_cycle(cap_pp, entry, def, Economy.RAW) / float(raw_here.size())
				income_lines.append("+%s  %s%s" % [BuildingDef._num(snappedf(got, 0.01)), def.display_name, cyc])
				net += got
			# Consumer: a converter whose fixed recipe uses this resource
			if def.inputs.has(rid):
				var used: float = float(def.inputs[rid]) * float(amt)
				expense_lines.append("−%s  %s%s" % [BuildingDef._num(snappedf(used, 0.01)), def.display_name, cyc])
				net -= used
		var body_lines: Array[String] = [header]
		if not income_lines.is_empty() or not expense_lines.is_empty():
			body_lines.append("")
			body_lines.append_array(income_lines)
			body_lines.append_array(expense_lines)
		var net_cost: String = ""
		if not income_lines.is_empty() or not expense_lines.is_empty():
			var net_sign := "+" if net >= 0.0 else ""
			net_cost = "%s%s per cycle" % [net_sign, BuildingDef._num(snappedf(net, 0.01))]
		TooltipManager.show_tip(cap_rd.unique_name, "\n".join(body_lines), net_cost)
		# Tint Net label red when negative
		if net_cost != "":
			TooltipManager.set_cost_color(Color(0.35, 0.85, 0.45) if net >= 0.0 else Color(0.90, 0.38, 0.28)))
	card.mouse_exited.connect(func() -> void:
		TooltipManager.hide_tip())

	return card

func _details_section(parent: VBoxContainer, title: String) -> void:
	var lbl := Label.new()
	lbl.text = title
	_apply_orbitron(lbl, 8)
	lbl.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
	parent.add_child(lbl)
	var sep := HSeparator.new()
	parent.add_child(sep)

func _fill_uncolonized_details(vbox: VBoxContainer, data: PlanetData) -> void:
	_fill_modifiers_section(vbox, data)
	_details_section(vbox, "PLANET INFO")
	_details_row(vbox, "Type", PlanetData.Type.keys()[data.planet_type].capitalize())
	var size_str := "Small" if data.planet_size < 0.8 else ("Large" if data.planet_size > 1.3 else "Medium")
	_details_row(vbox, "Size", size_str)
	if data.has_atmosphere:
		var atm := "Thin" if data.atmosphere_density < 0.4 else ("Dense" if data.atmosphere_density > 0.7 else "Standard")
		_details_row(vbox, "Atm.", atm)
	else:
		_details_row(vbox, "Atm.", "None", Color(0.6, 0.4, 0.4))
	_details_section(vbox, "STATUS")
	_details_row(vbox, "Colony", "Not established", Color(0.65, 0.45, 0.35))
	_fill_deposits_section(vbox, data)

func _fill_colonized_details(vbox: VBoxContainer, data: PlanetData, _pp: PlanetProgress) -> void:
	_fill_modifiers_section(vbox, data)
	_details_section(vbox, "PLANET INFO")
	_details_row(vbox, "Type", PlanetData.Type.keys()[data.planet_type].capitalize())
	var size_str := "Small" if data.planet_size < 0.8 else ("Large" if data.planet_size > 1.3 else "Medium")
	_details_row(vbox, "Size", size_str)
	if data.has_atmosphere:
		var atm := "Thin" if data.atmosphere_density < 0.4 else ("Dense" if data.atmosphere_density > 0.7 else "Standard")
		_details_row(vbox, "Atm.", atm)
	else:
		_details_row(vbox, "Atm.", "None", Color(0.6, 0.4, 0.4))
	_fill_deposits_section(vbox, data)

## Left panel "MINERALS" — the body's minerals once discovered (a Production
## building or district completed here). Every site on the body yields all of them.
func _fill_deposits_section(vbox: VBoxContainer, data: PlanetData) -> void:
	if Economy.raw_for_body(data).is_empty():
		return
	_details_section(vbox, "MINERALS")
	if not GameState.is_body_surveyed(data.seed):
		_details_row(vbox, "Unknown", "build Production here", Color(0.55, 0.60, 0.78))
		return
	var br := GameState.get_body_resources_for(data)
	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 5)
	grid.add_theme_constant_override("v_separation", 5)
	for r: Dictionary in Economy.discovered_raw_for_body(data):
		var rd: ResourceData = br.resources.get(r["id"], null)
		if rd != null:
			grid.add_child(_mineral_grid_card(rd, 0.0, false, ""))
	vbox.add_child(grid)

## Active building count for a district (for night-light glow size).
## Excludes constructing and user-paused buildings.
func _district_night_size(data: PlanetData, district_label: String) -> int:
	var pp := GameState.get_planet(data.seed)
	var total: int = 0
	var entries := pp.buildings_in_district(district_label)
	for i in entries.size():
		var b: Dictionary = entries[i]
		if b.get("constructing", false):
			continue
		var pm_key: String  = "%d:%s:%s" % [data.seed, district_label, b.get("uid", "-1")]
		if ProductionManager.is_user_paused(pm_key):
			continue
		total += b.get("amount", 1)
	# A finished district is lived in even before it has buildings; a City
	# also glows with every district built under it.
	var me := _find_poi(data, district_label)
	if me != null and not me.constructing:
		total += 2 if me.is_city() else 1
		if me.is_city():
			for child: POIData in data.custom_pois:
				if child.parent_city == district_label and not child.constructing and not child.is_orbital():
					total += 1
	return total

func _update_poi_night_sizes(data: PlanetData) -> void:
	for i in poi_layer._pois.size():
		var label: String = poi_layer._pois[i]["label"]
		poi_layer._pois[i]["data"]["night_size"] = _district_night_size(data, label)

## Returns total energy balance (positive = surplus) and per-district breakdown dict.
func _planet_energy_breakdown(pp: PlanetProgress, data: PlanetData) -> Dictionary:
	var total: float = 0.0
	var by_district: Dictionary = {}  # label -> float
	for b: Dictionary in pp.buildings:
		var contrib := ProductionManager.entry_energy(pp, b)
		if contrib == 0.0:
			continue
		var label: String = b.get("district_id", "")
		total += contrib
		by_district[label] = by_district.get(label, 0.0) + contrib
	for poi: POIData in data.custom_pois:
		var base_e := ProductionManager.district_base(pp, poi, Economy.ENERGY)
		if base_e != 0.0 and not poi.is_orbital():
			total += base_e
			by_district[poi.label] = by_district.get(poi.label, 0.0) + base_e
	var result: Dictionary = { "total": total }
	for poi: POIData in data.custom_pois:
		if by_district.has(poi.label):
			result[poi.label] = by_district[poi.label]
	return result

func _planet_energy_balance(_pp: PlanetProgress) -> float:
	return ProductionManager.get_global_energy()

## A world's tags (PlanetTags): its size and atmosphere (always), its traits
## with their effect, and a "choose a trait" tag while a pick waits.
## [[text, HeroTag.Tone, tooltip, kind ("info" | "trait" | "pick")], …]
func _planet_tag_items(data: PlanetData) -> Array:
	if ColonyTutorial.is_simulation() and not GameState.is_scanned(data.seed):
		return [["?", HeroTag.Tone.PLAIN, Narrative.ui("course.unknown_size"), "info"],
			["?", HeroTag.Tone.PLAIN, Narrative.ui("course.unknown_atmosphere"), "info"]]
	var st := PlanetTags.size_tag(data)
	var at := PlanetTags.atmosphere_tag(data)
	var out: Array = [[st[0], HeroTag.Tone.PLAIN, st[1], "info"], [at[0], HeroTag.Tone.PLAIN, at[1], "info"]]
	for tid in PlanetTags.traits_of(data.seed):
		var def := TraitDef.find(String(tid))
		if def == null:
			continue
		out.append([def.display_name,
			HeroTag.Tone.GOOD if PlanetTags.is_positive(String(tid)) else HeroTag.Tone.PLAIN,
			"%s\n\n%s" % [def.description, PlanetTags.effect_bb(String(tid))], "trait"])
	if not PlanetTags.offers_of(data.seed).is_empty():
		out.append(["+ Choose a trait", HeroTag.Tone.GOOD, "A trait waits for this world: pick one of three.", "pick"])
	elif data.seed != GameState.home_planet_seed and not GameState.is_scanned(data.seed):
		out.append(["? Trait unknown", HeroTag.Tone.PLAIN, "Scan this world from orbit to find its trait.", "info"])
	return out

## The world's three trait slots (playtest 31.10): its trait; a pick waiting;
## a slot ready to open for Science and Rare Metals (then a pick of three,
## roguelite style); or locked, its requirement written on it.
func _build_trait_slots(data: PlanetData) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var pp := GameState.get_planet(data.seed)
	var gold := Color(0.95, 0.82, 0.45)
	for i in PlanetTags.SLOTS:
		var st := PlanetTags.slot_state(data, i)
		var label := ""
		var col := UIStyle.color(&"text_muted")
		var tip_title := "Trait slot %d" % (i + 1)
		var tip := ""
		var foot := ""
		var on_click := Callable()
		match st:
			PlanetTags.Slot.FILLED:
				var tid := String(PlanetTags.traits_of(data.seed)[i])
				var def := TraitDef.find(tid)
				label = def.display_name if def != null else tid
				if def != null:
					# the frame is the trait's rarity; say so (playtest 12.11 read
					# a green one as "still highlighted")
					col = def.rarity_color()
					tip_title = label
					tip = "%s\n\n%s\n\n%s" % [_bb(def.rarity_name() + " trait", "#" + col.to_html(false)),
						def.description, PlanetTags.effect_bb(tid)]
			PlanetTags.Slot.PICKING:
				label = "+ Choose a trait"
				col = UIStyle.color(&"good")
				tip = "A pick of three waits for this slot."
				on_click = func() -> void: GameOverlays.open_trait_picker(self, data.seed)
			PlanetTags.Slot.OPEN_TO_BUY:
				label = "Open slot"
				col = gold
				tip = "Open this slot, then pick one of three traits. Later slots roll rarer ones."
				foot = _full_cost_bb(PlanetTags.slot_cost(i), 0, data, pp)
				var cap_i := i
				on_click = func() -> void:
					if PlanetTags.unlock_slot(data, cap_i):
						AudioManager.play("building_done")
						GameOverlays.open_trait_picker(self, data.seed)
					else:
						AudioManager.play("error")
			PlanetTags.Slot.LOCKED:
				var need: int = Balance.cfg.trait_slot_levels[i]
				label = "Unexplored"   # the requirement is in its tip (playtest 31.10); shown as an icon
				tip = _bb("Requires planet level %d" % need, BB_BAD) + "\nThen pay to pick one of three traits."
				foot = _full_cost_bb(PlanetTags.slot_cost(i), 0, data, pp)
			PlanetTags.Slot.UNKNOWN:
				label = "? Unknown"
				tip = "Scan this world from orbit to find its first trait." if data.seed != GameState.home_planet_seed \
					else "This world's first trait."
		var b := Button.new()
		b.text = label
		# a closed slot is an icon, its words in the tip (playtest 12.11: the
		# Moon's first look was three text boxes)
		if st == PlanetTags.Slot.LOCKED or st == PlanetTags.Slot.UNKNOWN:
			b.text = ""
			b.icon = UIIcons.get_icon("explore" if st == PlanetTags.Slot.LOCKED else "unknown")
			b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			b.add_theme_constant_override("icon_max_width", 14)
			for ic_state: String in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color", "icon_disabled_color"]:
				b.add_theme_color_override(ic_state, col)
			if tip_title == "Trait slot %d" % (i + 1):
				tip_title = label.trim_prefix("? ")
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.add_theme_font_size_override("font_size", 10)
		var dim := st == PlanetTags.Slot.LOCKED or st == PlanetTags.Slot.UNKNOWN
		for state: String in ["normal", "hover", "pressed", "focus", "disabled"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(col, 0.05 if dim else (0.22 if state == "hover" else 0.12))
			sb.border_color = Color(col, 0.35 if dim else 0.75)
			sb.set_border_width_all(1)
			if dim:   # a closed slot: dashed look by a thinner, fainter frame
				sb.border_width_top = 1
			sb.set_corner_radius_all(3)
			sb.content_margin_left = 6.0
			sb.content_margin_right = 6.0
			sb.content_margin_top = 3.0
			sb.content_margin_bottom = 3.0
			b.add_theme_stylebox_override(state, sb)
		for fc: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(fc, col.lightened(0.15) if not dim else col)
		var cap_title := tip_title
		var cap_tip := tip
		var cap_foot := foot
		var cap_slot := i
		b.mouse_entered.connect(func() -> void:
			TooltipManager.show_tip(cap_title, cap_tip)
			if cap_foot != "":
				TooltipManager.set_footer("", cap_foot, Economy.can_pay(PlanetTags.slot_cost(cap_slot))))
		b.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		if on_click.is_valid():
			b.pressed.connect(func() -> void:
				TooltipManager.hide_tip()
				on_click.call())
		else:
			b.mouse_default_cursor_shape = Control.CURSOR_ARROW
		row.add_child(b)
	return row

## The world's tags as pills (rounded): grey info, green traits, a clickable pick.
func _fill_modifiers_section(vbox: VBoxContainer, data: PlanetData) -> void:
	var tag_row := HFlowContainer.new()
	tag_row.add_theme_constant_override("h_separation", 4)
	tag_row.add_theme_constant_override("v_separation", 5)
	tag_row.size_flags_horizontal = Control.SIZE_FILL
	for t: Array in _planet_tag_items(data):
		var pill := Button.new()
		pill.text = String(t[0])
		pill.add_theme_font_size_override("font_size", 10)
		var col: Color = Color(0.70, 0.75, 0.88) if t[1] == HeroTag.Tone.PLAIN else Color(0.55, 0.95, 0.60)
		for state: String in ["normal", "hover", "pressed", "focus", "disabled"]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(col, 0.22 if state == "hover" else 0.12)
			sb.border_color = Color(col, 0.75)
			sb.set_border_width_all(1)
			sb.set_corner_radius_all(9)
			sb.content_margin_left = 9.0
			sb.content_margin_right = 9.0
			sb.content_margin_top = 2.0
			sb.content_margin_bottom = 2.0
			pill.add_theme_stylebox_override(state, sb)
		for fc: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			pill.add_theme_color_override(fc, col.lightened(0.15))
		var cap_t := t
		pill.mouse_entered.connect(func() -> void: TooltipManager.show_tip(String(cap_t[0]), String(cap_t[2])))
		pill.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		if t[3] == "pick":
			pill.pressed.connect(func() -> void:
				TooltipManager.hide_tip()
				GameOverlays.open_trait_picker(self, data.seed))
		else:
			pill.mouse_default_cursor_shape = Control.CURSOR_ARROW
		tag_row.add_child(pill)
	vbox.add_child(tag_row)

## Excavation marks on the open world (Excavations.sites_on).
func _refresh_excavation_sites() -> void:
	if current_data != null and poi_layer != null and is_instance_valid(poi_layer):
		poi_layer.sites = Excavations.sites_on(current_data)
		poi_layer.queue_redraw()

var _course_excavation_focused := false

func _focus_course_excavation() -> bool:
	if _course_excavation_focused:
		return _focus_tween == null or not _focus_tween.is_running()
	_refresh_excavation_sites()
	for site: Dictionary in poi_layer.sites:
		if site.get("id", "") == ColonyTutorial.FIRST_DIG:
			_course_excavation_focused = true
			_focus_on_site(rad_to_deg(float(site["lon"])), rad_to_deg(float(site["lat"])), 0.6)
			return false
	return false

func _aim_course_excavation() -> void:
	if CursorManager.keys_mode and not _world_cursor_active:
		_set_world_cursor(true)

func _course_excavation_rect() -> Rect2:
	var site_position: Vector2 = poi_layer.course_excavation_position(ColonyTutorial.FIRST_DIG)
	return Rect2(site_position - Vector2(18, 18), Vector2(36, 36)) if site_position.is_finite() else Rect2()

func _on_excavation_clicked(id: String) -> void:
	if ColonyTutorial.is_simulation():
		if id == ColonyTutorial.FIRST_DIG and not Narrative.is_busy():
			ColonyTutorial.note("excavation_intro")
		return
	StoryDialog.open(self, id)

func _build_system_panel() -> void:
	if _system_dock and is_instance_valid(_system_dock):
		_system_dock.queue_free()
		_system_dock = null
		
	# The bottom dock showing the local system moons has been removed
	# since players can now view and click moons in the Local System mode.

func _build_companion_moons(_data: PlanetData) -> void:
	pass   # replaced by bottom dock in _build_system_panel

func _on_planet_hover_on() -> void:
	pass

func _on_planet_hover_off() -> void:
	pass

func _position_companions() -> void:
	pass

func _setup_lowres_planet() -> void:
	var cont := planet_renderer.get_parent() as Control
	_planet_vp = SubViewport.new()
	_planet_vp.transparent_bg = true
	_planet_vp.disable_3d = true
	_planet_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_planet_vp.size = Vector2i(64, 64)
	_planet_px = ColorRect.new()
	_planet_px.material = planet_renderer.material
	_planet_vp.add_child(_planet_px)
	cont.add_child(_planet_vp)
	_planet_view = TextureRect.new()
	_planet_view.texture = _planet_vp.get_texture()
	_planet_view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_planet_view.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_planet_view.stretch_mode = TextureRect.STRETCH_SCALE
	_planet_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# outside the container, so its zoom clip doesn't cut it: the globe runs on
	# under the side panel and shows while the panel slides (playtest 31.10)
	add_child(_planet_view)
	move_child(_planet_view, cont.get_index())
	# the full-res renderer no longer draws; it keeps handling input + geometry
	planet_renderer.visible = false

## Sizes the low-res render to exactly one texel per planet pixel and lays the
## upscaled view over the renderer's rect (same centre, same height).
func _update_aspect() -> void:
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null:
		return
	# The renderer is hidden (it only handles input + geometry) — keep its rect
	# glued to the container explicitly rather than trusting hidden-layout updates.
	var cont := planet_renderer.get_parent() as Control
	if cont != null and (planet_renderer.position != Vector2.ZERO or planet_renderer.size != cont.size):
		planet_renderer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var s := planet_renderer.size
	if s.y <= 0.0:
		return
	var vh := maxi(1, int(round(float(mat.get_shader_parameter("pixel_count")))))
	var cell := s.y / float(vh)
	# also cover the strip left of the container (under the side panel), the same
	# on the right so the globe stays centred; what runs off screen is not seen
	var extra := maxf(0.0, cont.global_position.x) if cont != null else 0.0
	var vw := int(ceil((s.x + 2.0 * extra) / cell))
	vw += vw % 2   # even width keeps the globe centred on a texel boundary
	mat.set_shader_parameter("aspect_ratio", float(vw) / float(vh))
	if _planet_vp == null:
		return
	if _planet_vp.size != Vector2i(vw, vh):
		_planet_vp.size = Vector2i(vw, vh)
		_planet_px.size = Vector2(vw, vh)
	_planet_view.z_index = planet_renderer.z_index
	_planet_view.size = Vector2(float(vw) * cell, s.y)
	_planet_view.global_position = planet_renderer.global_position + Vector2((s.x - _planet_view.size.x) * 0.5, 0.0)
	poi_layer.pixel_grid_origin = _planet_view.global_position

func _on_resize() -> void:
	await get_tree().process_frame
	_apply_zoom()

func _setup_orbital_layer(planet_seed: int) -> void:
	# Same planet reloaded (a district placed, a level gained…): keep the layer,
	# so ships mid-landing and orbit reveals aren't cut off.
	if _orbital_layer != null and is_instance_valid(_orbital_layer) \
			and not _orbital_layer.is_queued_for_deletion() and _orbital_layer._planet_seed == planet_seed:
		return
	# Disconnect any previous ShipManager bindings to avoid accumulation
	if ShipManager.ship_added.is_connected(_on_ship_roster_changed):
		ShipManager.ship_added.disconnect(_on_ship_roster_changed)
	if ShipManager.ship_arrived.is_connected(_on_ship_roster_changed):
		ShipManager.ship_arrived.disconnect(_on_ship_roster_changed)
	# Remove old layer if switching planets
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.queue_free()
	var layer := OrbitalLayer.new()
	layer.z_index = 5   # above planet, below HUD rings
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	planet_renderer.get_parent().add_child(layer)
	layer.setup(planet_seed)
	layer.ship_hovered.connect(func(_ship: ShipData, _pos: Vector2) -> void:
		pass)   # Name drawn directly on OrbitalLayer canvas (like districts)
	layer.ship_unhovered.connect(func() -> void:
		pass)
	layer.ship_clicked.connect(func(ship: ShipData) -> void:
		TooltipManager.hide_tip()
		layer.suppress_label = true
		_show_ship_panel(ship, layer))
	layer.ship_deselected.connect(func() -> void:
		layer.suppress_label = false
		_close_ship_panel()
		_close_radial_menu())
	layer.ship_right_clicked.connect(func(ship: ShipData, gpos: Vector2) -> void:
		_show_radial_menu(ship, gpos, layer))
	layer.landing_site_for = _ship_landing_site
	layer.ship_landed.connect(func(landed_ship: ShipData) -> void:
		# Return cargo to planet storage on landing
		var dest_pp := GameState.get_planet(landed_ship.orbit_seed)
		if dest_pp != null and not landed_ship.cargo.is_empty():
			for res_id: String in landed_ship.cargo:
				GameState.add_resource(res_id, float(landed_ship.cargo[res_id]))
			GameState.planet_progress_changed.emit(landed_ship.orbit_seed)
		if current_data != null: _refresh_active_panel())
	ShipManager.ship_arrived.connect(_on_ship_roster_changed)
	ShipManager.ship_added.connect(_on_ship_roster_changed)
	layer.station_poi_clicked.connect(func(poi_label: String) -> void:
		if current_data == null: return
		for poi: POIData in current_data.custom_pois:
			if poi.label == poi_label and poi.is_orbital():
				layer.set_selected_station(poi_label)
				poi_layer.deselect_all()
				_reveal_panel()
				if Leveling.is_orbit_city(current_data, poi):   # the Orbit's centre opens the Orbit
					_build_orbit_panel(current_data)
					return
				_active_district_poi = poi
				_build_district_panel(poi, current_data)
				return)
	_orbital_layer = layer
	_add_orbit_toggle(planet_renderer.get_parent(), layer)
	_register_ship_commands(layer)

func _on_ship_roster_changed(ship: ShipData) -> void:
	if current_data != null and ship.orbit_seed == current_data.seed:
		_refresh_active_panel()

func _register_ship_commands(layer: OrbitalLayer) -> void:
	ShipCommandRegistry.register_callable("deselect",
		func(_ship: ShipData, _l: OrbitalLayer) -> void: layer.deselect())
	ShipCommandRegistry.register_callable("land",
		func(ship: ShipData, _l: OrbitalLayer) -> void:
			_close_ship_panel()
			layer.start_landing(ship))
	ShipCommandRegistry.register_callable("solar_view",
		func() -> void:
			CursorManager.set_state(CursorManager.State.EXIT)
			_go_back())
	ShipCommandRegistry.register_callable("rendezvous",
		func(ship: ShipData, _l: OrbitalLayer) -> void:
			_show_rendezvous_picker(ship, layer))
	if layer.rendezvous_reached.get_connections().is_empty():
		layer.rendezvous_reached.connect(func(ship: ShipData, target: ShipData) -> void:
			# rendezvous reached
			# Floating text at meeting point
			var sv := layer._project(ship, ship.orbit_angle)
			var r: float = layer._planet_radius * ship.orbit_radius
			var nx: float = sv.x / r; var ny: float = sv.y / r
			var lat_r: float = -asin(clampf(ny, -1.0, 1.0))
			var lon_r: float = asin(clampf(nx / maxf(cos(lat_r), 0.01), -1.0, 1.0))
			poi_layer.spawn_floating_text(
				rad_to_deg(lon_r + layer._planet_rotation), rad_to_deg(lat_r),
				"Rendezvous", Color(0.30, 0.92, 1.0, 1.0), 12)
			# Execute rendezvous_tasks from the current move_station entry
			var lon_deg2: float = rad_to_deg(lon_r + layer._planet_rotation)
			var lat_deg2: float = rad_to_deg(lat_r) + 2.0
			var ms_task: Dictionary = ship.mission_tasks[ship.mission_task_index]
			ship.mission_task_index += 1  # past move_station
			for t: Dictionary in ms_task.get("rendezvous_tasks", []):
				var ttype: String = t.get("type", "")
				if ttype == "deliver":
					for res_id: String in ship.cargo:
						target.cargo[res_id] = target.cargo.get(res_id, 0) + ship.cargo[res_id]
					ship.cargo.clear()
					poi_layer.spawn_floating_text(lon_deg2, lat_deg2, "Delivered!", Color(0.35, 1.0, 0.50, 1.0), 11)
				elif ttype == "pickup":
					var res_id: String = t.get("transfer_resource", "")
					var want: int      = t.get("transfer_amount", 0)
					var avail: int     = int(target.cargo.get(res_id, 0))
					var take: int      = mini(want, avail)
					if take > 0:
						target.cargo[res_id] = avail - take
						ship.cargo[res_id]   = ship.cargo.get(res_id, 0) + take
					poi_layer.spawn_floating_text(lon_deg2, lat_deg2, "Loaded x%d!" % take, Color(0.35, 1.0, 0.50, 1.0), 11)
			# Normalize orbit_node for clean landing trajectory
			if ship.orbit_node != 0.0:
				var anchor: Vector2 = layer._project_2d(ship, ship.orbit_angle)
				ship.orbit_node = 0.0
				var a: float = ship.orbit_angle
				for _i: int in 16:
					var p0: Vector2 = layer._project_2d(ship, a)
					var p1: Vector2 = layer._project_2d(ship, a + 0.005)
					var tangent: Vector2 = (p1 - p0) / 0.005
					var err: Vector2 = p0 - anchor
					if tangent.length_squared() < 0.0001:
						break
					a -= err.dot(tangent) / tangent.length_squared()
				ship.orbit_angle = a
			_advance_mission(ship))

## Ship info panel — appears at bottom-left of planet view when a ship is selected.
func _show_ship_panel(ship: ShipData, _layer: OrbitalLayer) -> void:
	_close_ship_panel()
	# Station ships also open the district panel immediately
	if ship.ship_type == "station" and current_data != null:
		_open_station_district(ship, planet_renderer.get_parent())
	var planet_cont: Control = planet_renderer.get_parent()

	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TooltipPanel"
	panel.z_index = 10
	panel.custom_minimum_size = Vector2(180, 0)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	# Name + status on the same row (name left, status right)
	var title_row := HBoxContainer.new()
	title_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(title_row)

	var name_lbl := Label.new()
	name_lbl.text = ship.ship_name
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_orbitron(name_lbl, 11)
	name_lbl.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke"))
	title_row.add_child(name_lbl)

	var status_lbl := Label.new()
	status_lbl.text = "In orbit" if not ship.is_travelling() else "En route…"
	status_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_apply_orbitron(status_lbl, 9)
	status_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.80))
	title_row.add_child(status_lbl)

	# Cargo — inventory card style matching PlanetOverview
	if not ship.cargo.is_empty():
		var sep := HSeparator.new()
		sep.add_theme_color_override("color", Color(UIStyle.color(&"text_bright"), 0.12))
		vbox.add_child(sep)
		var cargo_grid := GridContainer.new()
		cargo_grid.columns = 4
		cargo_grid.add_theme_constant_override("h_separation", 4)
		cargo_grid.add_theme_constant_override("v_separation", 4)
		vbox.add_child(cargo_grid)
		for rid: String in ship.cargo:
			var rd: ResourceData = GameState.known_resources.get(rid, null)
			if rd == null:
				continue
			cargo_grid.add_child(_mineral_grid_card(rd, ship.cargo[rid], true))

	# ── Capacity row ─────────────────────────────────────────────────────────
	var cap_sep := HSeparator.new()
	cap_sep.add_theme_color_override("color", Color(UIStyle.color(&"text_bright"), 0.10))
	vbox.add_child(cap_sep)

	var cap_row := HBoxContainer.new()
	cap_row.add_theme_constant_override("separation", 6)
	vbox.add_child(cap_row)

	var cargo_hint := Label.new()
	cargo_hint.text = "right-click for actions"
	cargo_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_orbitron(cargo_hint, 7)
	cargo_hint.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.5))
	cargo_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_row.add_child(cargo_hint)

	# Cargo weight used / capacity — bottom right
	var ship_cap: int = 60 if ship.ship_type == "station" else 20
	var ship_used: int = 0
	for rid: String in ship.cargo:
		var rd2: ResourceData = GameState.known_resources.get(rid, null)
		if rd2 != null:
			ship_used += (rd2.rarity + rd2.tier - 1) * int(ship.cargo[rid])
	var cap_lbl3 := Label.new()
	cap_lbl3.text = "%d / %d" % [ship_used, ship_cap]
	_apply_orbitron(cap_lbl3, 7)
	cap_lbl3.add_theme_color_override("font_color",
		UIStyle.color(&"good") if ship_used <= ship_cap else UIStyle.color(&"bad"))
	cap_lbl3.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cap_lbl3.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_row.add_child(cap_lbl3)

	panel.anchor_left = 0; panel.anchor_top = 0
	panel.anchor_right = 0; panel.anchor_bottom = 0
	planet_cont.add_child(panel)
	_ship_panel = panel

func _close_ship_panel() -> void:
	if _ship_panel != null and is_instance_valid(_ship_panel):
		_ship_panel.queue_free()
	_ship_panel = null

## Info panel for a ship that is currently launching (not yet in orbit).
func _show_launch_info_panel(anim_d: Dictionary, container: Control) -> void:
	_close_ship_panel()

	var panel := PanelContainer.new()
	panel.theme_type_variation = &"TooltipPanel"
	panel.z_index = 10
	panel.custom_minimum_size = Vector2(180, 0)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	panel.add_child(vbox)

	# Title row
	var title_row := HBoxContainer.new()
	title_row.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.add_child(title_row)

	var name_lbl := Label.new()
	name_lbl.text = anim_d.get("ship_name", "Ship")
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_orbitron(name_lbl, 11)
	name_lbl.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke"))
	title_row.add_child(name_lbl)

	var type_lbl := Label.new()
	type_lbl.text = anim_d.get("ship_type", "shuttle").capitalize()
	_apply_orbitron(type_lbl, 9)
	type_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.75))
	title_row.add_child(type_lbl)

	var status_lbl := Label.new()
	status_lbl.text = "launching to orbit"
	_apply_orbitron(status_lbl, 8)
	status_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"good"), 0.80))
	vbox.add_child(status_lbl)

	# Cargo
	var cargo: Dictionary = anim_d.get("ship_cargo", {})
	if not cargo.is_empty():
		var sep := HSeparator.new()
		sep.add_theme_color_override("color", Color(UIStyle.color(&"text_bright"), 0.12))
		vbox.add_child(sep)
		var cargo_grid := GridContainer.new()
		cargo_grid.columns = 4
		cargo_grid.add_theme_constant_override("h_separation", 4)
		cargo_grid.add_theme_constant_override("v_separation", 4)
		vbox.add_child(cargo_grid)
		for rid: String in cargo:
			var rd: ResourceData = GameState.known_resources.get(rid, null)
			if rd != null:
				cargo_grid.add_child(_mineral_grid_card(rd, float(cargo[rid]), true))

	container.add_child(panel)
	_ship_panel = panel
	# Store rocket ref so _process can follow it each frame
	var rocket: Control = anim_d.get("rocket", null)
	panel.set_meta("launch_rocket", rocket if rocket != null else Control.new())
	if rocket != null and is_instance_valid(rocket):
		panel.position = rocket.position + Vector2(16, -40)

func _close_radial_menu() -> void:
	if _radial_menu != null and is_instance_valid(_radial_menu):
		_radial_menu.queue_free()
	_radial_menu = null
	CursorManager.set_state(CursorManager.State.NORMAL)

func _show_planet_radial_menu(global_pos: Vector2) -> void:
	var defs := ShipCommandRegistry.get_planet_commands()
	var actions: Array[Dictionary] = []
	for def: ShipCommandDef in defs:
		if not ShipCommandRegistry.has_callable(def.command_id):
			continue
		var cb: Callable = ShipCommandRegistry.get_callable(def.command_id)
		actions.append({
			"icon":   def.icon,
			"label":  def.label,
			"color":  def.color,
			"action": func() -> void: cb.call(),
		})
	if actions.is_empty():
		return
	_show_radial_menu_at(actions, global_pos)

func _show_radial_menu(ship: ShipData, global_pos: Vector2, layer: OrbitalLayer) -> void:
	var defs := ShipCommandRegistry.get_ship_commands(ship.ship_type)
	var actions: Array[Dictionary] = []
	for def: ShipCommandDef in defs:
		if not ShipCommandRegistry.has_callable(def.command_id):
			continue
		var cb: Callable = ShipCommandRegistry.get_callable(def.command_id)
		actions.append({
			"icon":   def.icon,
			"label":  def.label,
			"color":  def.color,
			"action": func() -> void: cb.call(ship, layer),
		})
	if actions.is_empty():
		return
	_show_radial_menu_at(actions, global_pos, ship)

func _show_radial_menu_at(actions: Array[Dictionary], global_pos: Vector2,
		follow_ship: ShipData = null) -> void:
	_close_radial_menu()
	var container: Control = planet_renderer.get_parent()
	var local_pos: Vector2 = global_pos - container.get_global_rect().position

	const RADIUS:   float = 52.0
	const BTN_R:    float = 16.0
	const FADE_DUR: float = 0.12

	var menu := Control.new()
	menu.mouse_filter = Control.MOUSE_FILTER_STOP
	menu.z_index = 20
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	container.add_child(menu)
	_radial_menu = menu

	# Full-screen backdrop: click outside closes menu
	var backdrop := Control.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			_close_radial_menu())
	menu.add_child(backdrop)

	# ESC is handled in _input when _radial_menu != null

	# Pivot: all radial elements live here; repositioned each frame when following a ship
	var pivot := Control.new()
	pivot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pivot.z_index = 1
	pivot.position = local_pos
	menu.add_child(pivot)
	if follow_ship != null:
		menu.set_meta("follow_ship", follow_ship)
		menu.set_meta("pivot_node",  pivot)

	# Connector lines — drawn in pivot-local space (origin = ship center)
	var lines_ctrl := Control.new()
	lines_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line_fade: Array[float] = [0.0]
	var line_endpoints: Array[Vector2] = []
	lines_ctrl.draw.connect(func() -> void:
		for ep: Vector2 in line_endpoints:
			lines_ctrl.draw_line(Vector2.ZERO, ep,
				Color(0.5, 0.6, 0.9, 0.25 * line_fade[0]), 1.0, true))
	pivot.add_child(lines_ctrl)

	var n: int = actions.size()
	for i in n:
		var angle: float = -PI * 0.5 + (float(i) / maxf(float(n), 1.0)) * TAU if n > 1 else -PI * 0.5
		var btn_center: Vector2 = Vector2(cos(angle), sin(angle)) * RADIUS
		line_endpoints.append(btn_center)

		var btn_ctrl := Control.new()
		btn_ctrl.position = btn_center - Vector2(BTN_R, BTN_R)
		btn_ctrl.custom_minimum_size = Vector2(BTN_R * 2.0, BTN_R * 2.0)
		btn_ctrl.size                = Vector2(BTN_R * 2.0, BTN_R * 2.0)
		btn_ctrl.mouse_filter = Control.MOUSE_FILTER_STOP
		btn_ctrl.z_index = 2

		var ac: Dictionary        = actions[i]
		var btn_color: Color      = ac["color"]
		var btn_hovered: Array[bool]  = [false]
		var fade_ref: Array[float]    = [0.0]

		btn_ctrl.draw.connect(func() -> void:
			var f: float = fade_ref[0]
			var h: bool  = btn_hovered[0]
			btn_ctrl.draw_circle(Vector2(BTN_R, BTN_R), BTN_R,
				Color(0.06, 0.08, 0.18, 0.93 * f))
			if h:
				btn_ctrl.draw_circle(Vector2(BTN_R, BTN_R), BTN_R,
					Color(btn_color, 0.18 * f))
			var pts := PackedVector2Array()
			for k in 24:
				var a: float = float(k) / 24.0 * TAU
				pts.append(Vector2(BTN_R + cos(a) * (BTN_R - 1.0),
								   BTN_R + sin(a) * (BTN_R - 1.0)))
			pts.append(pts[0])
			btn_ctrl.draw_polyline(pts, Color(btn_color, (0.75 if h else 0.40) * f), 1.5, true)
			var font: Font = ThemeDB.fallback_font
			var txt: String = ac["icon"]
			var tsz := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
			var tp := Vector2(BTN_R - tsz.x * 0.5, BTN_R + tsz.y * 0.38)
			btn_ctrl.draw_string(font, tp + Vector2(0, 1), txt,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0, 0, 0, 0.55 * f))
			btn_ctrl.draw_string(font, tp, txt,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(btn_color, f)))

		var lbl := Label.new()
		lbl.text = ac["label"]
		_apply_orbitron(lbl, 7)
		lbl.add_theme_color_override("font_color", Color(btn_color, 0.70))
		var font_tmp: Font = ThemeDB.fallback_font
		var lsz := font_tmp.get_string_size(ac["label"], HORIZONTAL_ALIGNMENT_LEFT, -1, 7)
		lbl.position = Vector2(BTN_R - lsz.x * 0.5, BTN_R * 2.0 + 3.0)
		btn_ctrl.add_child(lbl)

		btn_ctrl.mouse_entered.connect(func() -> void:
			btn_hovered[0] = true
			btn_ctrl.queue_redraw()
			CursorManager.set_state(CursorManager.State.POINTER))
		btn_ctrl.mouse_exited.connect(func() -> void:
			btn_hovered[0] = false
			btn_ctrl.queue_redraw()
			CursorManager.set_state(CursorManager.State.NORMAL))
		btn_ctrl.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton:
				var mb2 := ev as InputEventMouseButton
				if mb2.button_index == MOUSE_BUTTON_LEFT and mb2.pressed:
					_close_radial_menu()
					(ac["action"] as Callable).call())

		pivot.add_child(btn_ctrl)

		var tw := create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_method(func(v: float) -> void:
			fade_ref[0] = v
			line_fade[0] = v
			btn_ctrl.queue_redraw()
			lines_ctrl.queue_redraw(), 0.0, 1.0, FADE_DUR)

## Orbit visibility toggle: next to the LENS button (left of it) in the top
## row; at the planet view's bottom-left while this world has no lens bar.
var _orbit_btn: Button = null
const ORBIT_OFF_ALPHA := 0.45
var _orbit_home: Control = null   # the planet view's container (the fallback spot)

func _add_orbit_toggle(planet_cont: Control, layer: OrbitalLayer) -> void:
	for ch: Node in planet_cont.get_children():
		if ch.get_meta("orbit_toggle", false):
			ch.queue_free()
	if is_instance_valid(_orbit_btn):
		_orbit_btn.queue_free()

	# an icon-only themed button beside the lens button; dimmed while off
	var btn := IconButton.create("", "orbit")
	btn.set_meta("orbit_toggle", true)
	btn.z_index = 12
	var sync := func() -> void:
		btn.modulate.a = 1.0 if layer.visible else ORBIT_OFF_ALPHA
	sync.call()
	btn.pressed.connect(func() -> void:
		AudioManager.play("click")
		layer.visible = not layer.visible
		_orbits_shown = layer.visible   # flights and lanes between worlds too
		sync.call())
	btn.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		TooltipManager.show_tip("Orbits", ("Hide" if layer.visible else "Show") + " the orbits, flights and lanes."))
	btn.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())

	_orbit_btn = btn
	_orbit_home = planet_cont
	planet_cont.add_child(btn)
	_mount_orbit_toggle()
	# nothing to toggle until the world has an Orbit
	var show_if_orbit := func() -> void:
		var v := current_data != null and Leveling.orbit_hub(current_data) != null
		if btn.visible != v:
			btn.visible = v
			if btn.get_parent() == _lens_top:
				_place_lens_bar.call_deferred()   # the row's width changed
	show_if_orbit.call()
	var t := Timer.new()
	t.wait_time = 0.5
	t.autostart = true
	t.timeout.connect(show_if_orbit)
	btn.add_child(t)

## Puts the orbit toggle beside the LENS button, or back at the bottom-left
## of the planet view when there is no lens bar.
func _mount_orbit_toggle() -> void:
	if not is_instance_valid(_orbit_btn):
		return
	var to_lens := is_instance_valid(_lens_top)
	var target: Node = _lens_top if to_lens else _orbit_home
	if not is_instance_valid(target):
		return
	if _orbit_btn.get_parent() != target:
		if _orbit_btn.get_parent() != null:
			_orbit_btn.get_parent().remove_child(_orbit_btn)
		target.add_child(_orbit_btn)
	if to_lens:
		_lens_top.move_child(_orbit_btn, 0)   # left of the LENS button
		_orbit_btn.size_flags_vertical = Control.SIZE_FILL
		# a square as tall as the lens button, so the row stays inside the
		# resource bar (IconButton's own minimum, 26 px, stuck out of it)
		var h := _lens_main.get_combined_minimum_size().y if is_instance_valid(_lens_main) else 20.0
		var sb := _orbit_btn.get_theme_stylebox("normal")
		var icon_px := maxf(10.0, h - sb.content_margin_top - sb.content_margin_bottom)
		(_orbit_btn.get_node("Row/Icon") as Control).custom_minimum_size = Vector2(icon_px, icon_px)
		(_orbit_btn as IconButton).min_size = Vector2(h, h)
	else:
		_orbit_btn.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 12)
		_orbit_btn.offset_left  += 28   # clear of the panel's open/close arrow
		_orbit_btn.offset_right += 28

var _last_hud_h := -1.0

func _process(delta: float) -> void:
	# drag easing / fling first, so every layer this frame sees the same globe
	planet_renderer.tick_motion(delta)
	_tick_course_camera()
	_maybe_choose_starter_advisor()
	_place_objectives()
	if not _build_tip_ctx.is_empty():
		_show_build_row_tip()   # Shift / Ctrl change how many a click buys
	_poll_slot_dropdown(delta)
	_tick_spaceport_focus()
	_tick_moon_reveal()
	_tick_surface_scan(delta)
	_tick_lander_watch()
	_tick_departure_fx(delta)
	_tick_cam_follow(delta)
	# the panel places itself (its offset_top stays 0), so re-apply only when the
	# HUD bar's height changes — comparing offset_top re-ran this every frame
	var hud_h := _hud_bar_height()
	if absf(hud_h - _last_hud_h) > 0.5:
		_last_hud_h = hud_h
		_apply_panel_t(_panel_t)
	_update_tutorial_highlight()
	_update_aspect()
	_tick_zoom(delta)
	_update_placement_hover()
	_tick_lens_tip()
	_fade_lens_ui()
	_sync_bar_reserve()
	_tick_lander(delta)
	_tick_companions()
	_tick_key_spin(delta)
	if _world_cursor_active and planet_renderer != null:   # the view may resize under it
		TooltipManager.set_world_point(planet_renderer.global_position + planet_renderer.size * 0.5)
	if _reveal_ghost != null and is_instance_valid(_reveal_ghost) and not _switching_body:
		var gr := _globe_rect(_base_radius, _zoom)   # fading stand-in stays on the real globe
		_reveal_ghost.global_position = gr.position
		_reveal_ghost.size = gr.size
	var pmat := planet_renderer.material as ShaderMaterial
	if pmat != null:
		pmat.set_shader_parameter("district_reveal",   _district_reveal)
		pmat.set_shader_parameter("district_hover",    _shader_slot(poi_layer._hovered_index))
		pmat.set_shader_parameter("district_selected", _shader_slot(poi_layer._selected_index))
		# More districts than the shader draws: re-pick the visible ones as the globe turns
		if _territories.size() > MAX_TERRITORIES:
			var vc := _view_center_n()
			if vc != Vector3.ZERO and (_shader_view_n == Vector3.ZERO or vc.dot(_shader_view_n) < cos(deg_to_rad(4.0))):
				_push_shader_districts()
		pmat.set_shader_parameter("border_alpha", smoothstep(ZOOM_BORDER_START, ZOOM_BORDER_FULL, _zoom))
	# Holding Alt (or R3 Overview mode) shows the network overview: every district (any zoom) with an
	# arc to the City it belongs to.
	var overview := (Input.is_key_pressed(KEY_ALT) or _pad_inspect == PadInspect.OVERVIEW) and current_data != null
	poi_layer.show_overlay = overview
	# Holding Ctrl (or R3 Overview mode) shows every district's border (any zoom).
	var all_borders := (Input.is_key_pressed(KEY_CTRL) or _pad_inspect == PadInspect.OVERVIEW) and current_data != null
	if pmat != null:
		pmat.set_shader_parameter("show_all_borders", 1.0 if all_borders else 0.0)
		if all_borders:
			pmat.set_shader_parameter("border_alpha", 1.0)
	# zoomed out only cities show; their districts fade in as you zoom
	poi_layer.detail = 1.0 if overview else smoothstep(ZOOM_DETAIL_START, ZOOM_DETAIL_FULL, _zoom)
	# hold H (or R3 Clean mode) to hide markers + labels and see just the planet and its cities
	var typing := get_viewport().gui_get_focus_owner() is LineEdit
	var hide_markers := ((Input.is_key_pressed(KEY_H) and not typing) or _pad_inspect == PadInspect.CLEAN) and not overview
	_marker_vis_t = lerpf(_marker_vis_t, 0.0 if hide_markers else 1.0, 1.0 - exp(-delta * 16.0))
	poi_layer.marker_vis = _marker_vis_t
	# roads, sea lanes, ports and ships only once you're close
	poi_layer.road_vis = smoothstep(ZOOM_ROADS_START, ZOOM_ROADS_FULL, _zoom)
	if pmat != null:
		poi_layer.light_dir = (pmat.get_shader_parameter("light_direction") as Vector3).normalized()
	if _roads_dirty:
		_rebuild_roads()

	# Loop audio: construction (districts, buildings) or another timed process
	if current_data != null:
		AudioManager.set_activity(_is_constructing(current_data), _is_processing(current_data))

	if _ring_back != null or _ring_front != null:
		_ring_angle = planet_renderer.get_rotation_offset()
		if _ring_back  and is_instance_valid(_ring_back):  _ring_back.queue_redraw()
		if _ring_front and is_instance_valid(_ring_front): _ring_front.queue_redraw()

	_light_angle = fposmod(_light_angle + delta * LIGHT_SPEED, TAU)
	_apply_light_angle()
	_update_cursor()
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer._planet_radius   = planet_renderer._planet_radius_px
		_orbital_layer._planet_rotation = planet_renderer.get_rotation_offset()
		_orbital_layer._planet_tilt     = planet_renderer.tilt
		var _oc: Control = planet_renderer.get_parent()
		_orbital_layer._planet_center   = planet_renderer.global_position + planet_renderer.size * 0.5 - _oc.get_global_rect().position
		# Advance space station orbit angles
		if current_data != null:
			for poi: POIData in current_data.custom_pois:
				if poi.is_orbital():
					poi.orbit_angle = fposmod(poi.orbit_angle + poi.orbit_speed * delta, TAU)
		_orbital_layer.queue_redraw()
		# Keep ship panel glued to selected ship, on opposite side from nameplate leader
		if _ship_panel != null and is_instance_valid(_ship_panel):
			# Launch panel: follow rocket position
			if _ship_panel.has_meta("launch_rocket"):
				var lrocket = _ship_panel.get_meta("launch_rocket")  # untyped: may already be freed
				if is_instance_valid(lrocket):
					_ship_panel.position = lrocket.position + Vector2(16, -_ship_panel.size.y * 0.5)
				else:
					_close_ship_panel()  # rocket finished, close panel
			else:
				var sel: ShipData = _orbital_layer._selected_ship
				if sel != null:
					var sv := _orbital_layer._project(sel, sel.orbit_angle)
					var spos := _orbital_layer._planet_center + Vector2(sv.x, sv.y)
					var panel_size := _ship_panel.size
					var cont_size  := _oc.size
					var center_x := cont_size.x * 0.5
					var label_goes_right: bool = spos.x >= center_x
					var px: float
					if label_goes_right:
						px = spos.x - panel_size.x - 16.0
					else:
						px = spos.x + 16.0
					px = clampf(px, 8.0, cont_size.x - panel_size.x - 8.0)
					var py: float = spos.y - panel_size.y * 0.5
					py = clampf(py, 8.0, cont_size.y - panel_size.y - 8.0)
					_ship_panel.position = Vector2(px, py)

		# Follow ship with radial menu pivot
		if _radial_menu != null and is_instance_valid(_radial_menu) \
				and _radial_menu.has_meta("follow_ship"):
			var fship: ShipData = _radial_menu.get_meta("follow_ship")
			var piv: Control    = _radial_menu.get_meta("pivot_node")
			if fship != null and is_instance_valid(piv):
				var sv := _orbital_layer._project(fship, fship.orbit_angle)
				if _orbital_layer._is_occluded(sv):
					_close_radial_menu()
				else:
					piv.position = _orbital_layer._planet_center + Vector2(sv.x, sv.y)

	# Launch / deploy animations assume an untilted globe — lock the tilt only
	# while one is really flying, so a launch that never reports back can't
	# freeze the up/down camera for good.
	planet_renderer.tilt_locked = _tilt_lock_needed()
	if not _rocket_anims.is_empty():
		_tick_rocket_anim(delta)

	if not _deploy_anims.is_empty():
		_tick_deploy_anims(delta)

var _was_dragging: bool = false
func _update_cursor() -> void:
	if planet_renderer == null or planet_renderer._planet_radius_px <= 0:
		return
	if planet_renderer._dragging:
		CursorManager.set_state(CursorManager.State.GRAB)
		_was_dragging = true
	elif _was_dragging:
		CursorManager.set_state(CursorManager.State.NORMAL)
		_was_dragging = false

func _apply_light_angle() -> void:
	if planet_renderer == null:
		return
	# Just update the value — PlanetRenderer._process calls _update_light_direction()
	# at the END of every frame (after both parent and child _process have run),
	# so light_direction is always computed with fresh rotation_offset + light_angle.
	planet_renderer.light_angle = _light_angle



## The running scripted camera turn (_rotate_to_lon / _focus_on_site); a new
## one replaces it, and grabbing the globe cancels it.
var _focus_tween: Tween = null

func _new_focus_tween() -> Tween:
	if _focus_tween != null and _focus_tween.is_valid():
		_focus_tween.kill()
	planet_renderer.stop_motion()
	_focus_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	return _focus_tween

func _rotate_to_lon(lon_deg: float, duration: float = 0.45) -> void:
	var target  := fposmod(deg_to_rad(lon_deg), TAU)
	var current := fposmod(planet_renderer.get_rotation_offset(), TAU)
	var diff    := fposmod(target - current + PI, TAU) - PI
	var tween   := _new_focus_tween()
	tween.tween_method(
		func(v: float) -> void: planet_renderer.set_rotation_offset(v),
		current, current + diff, duration)
	# (launch animations follow the camera tilt — no need to level it first)

## Spins and tilts the globe so (lon, lat) lands in the centre of the view.
## The view centre sits at latitude = tilt, so tilt goes to the site's latitude;
## set_tilt() clamps it to the polar limit (±MAX_TILT).
func _focus_on_site(lon_deg: float, lat_deg: float, duration: float = 0.45) -> void:
	var target  := fposmod(deg_to_rad(lon_deg), TAU)
	var current := fposmod(planet_renderer.get_rotation_offset(), TAU)
	var diff    := fposmod(target - current + PI, TAU) - PI
	var tween   := _new_focus_tween()
	tween.tween_method(
		func(v: float) -> void: planet_renderer.set_rotation_offset(v),
		current, current + diff, duration)
	if not planet_renderer.tilt_locked:
		var tilt_target := clampf(deg_to_rad(lat_deg), -planet_renderer.MAX_TILT, planet_renderer.MAX_TILT)
		tween.parallel().tween_method(
			func(v: float) -> void: planet_renderer.set_tilt(v),
			planet_renderer.tilt, tilt_target, duration)

# ── Resource lenses ───────────────────────────────────────────────────────────

func _make_lens_button(text: String, _tint: Color, on_press: Callable) -> Button:
	var b := IconButton.create_text(text)
	b.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	b.mouse_exited.connect(func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	b.pressed.connect(func() -> void:
		AudioManager.play("click")
		on_press.call())
	return b

## Role buttons at the bottom of the planet view: pick a role (Energy,
## Population, Production, Science, Commercial) to see where it thrives — the
## visible features that boost it, strong (solid) or good (dotted). Same data as
## the map and the economy (FeatureMap.role_texture). Click again to clear.
func _rebuild_lens_bar() -> void:
	_bar_reserve_w = -1.0
	# the orbit toggle rides in the old bar's top row: take it out first
	if is_instance_valid(_orbit_btn) and is_instance_valid(_lens_top) and _orbit_btn.get_parent() == _lens_top:
		_lens_top.remove_child(_orbit_btn)
		if is_instance_valid(_orbit_home):
			_orbit_home.add_child(_orbit_btn)
	_lens_top = null
	if _lens_bar != null and is_instance_valid(_lens_bar):
		if tree_exiting.is_connected(_lens_bar.queue_free):
			tree_exiting.disconnect(_lens_bar.queue_free)
		_lens_bar.queue_free()
	_lens_buttons.clear()
	if current_data == null or not FeatureMap.has_map(current_data.seed) \
			or (current_data.seed == GameState.home_planet_seed and not ColonyTutorial.facility_ready("survey_office")):
		_mount_orbit_toggle()   # no lens bar: back to the bottom-left
		return
	if _role != "" and not GameState.is_scanned(current_data.seed):
		_set_role("")   # a lens left on from another world
	var cont := planet_renderer.get_parent() as Control
	# the lens button at the right end of the resource bar, its menu (hidden)
	# dropping down under it
	var row := VBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	row.add_theme_constant_override("separation", 4)
	row.z_index = 50
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lens_menu = PanelContainer.new()
	_lens_menu.theme_type_variation = &"PopupCard"
	_lens_menu.visible = false
	_lens_menu_open = false
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 3)
	_lens_menu.add_child(list)
	row.add_child(_lens_menu)
	# NORMAL: the plain map, no lens
	var nb := _make_lens_button(Narrative.ui("course.normal"), Color(0.80, 0.84, 0.95), func() -> void:
		if not ColonyTutorial.permits_lens_input(""):
			return
		_set_role("")
		ColonyTutorial.note("wind_lens_close")
		_set_lens_menu(false))
	nb.disabled = not ColonyTutorial.permits_lens_input("")
	nb.set_meta("tint", Color(0.80, 0.84, 0.95))
	nb.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Normal", "The plain map, no lens.\nHold Alt over the globe to name the geography under the mouse."))
	nb.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	_lens_buttons[""] = nb
	list.add_child(nb)
	for role: String in FeatureMap.ROLES:
		if not ColonyTutorial.lens_open(role):
			continue
		var info: Dictionary = FeatureMap.ROLES[role]
		var tint: Color = info["tint"]
		var cap_role := role
		var b := _make_lens_button(Narrative.ui("lens." + role).to_upper(), tint, func() -> void:
			if not ColonyTutorial.permits_lens_input(cap_role):
				return
			if not GameState.is_scanned(current_data.seed):
				AudioManager.play("error")
				_show_unlock_toast("Not scanned yet", "Scan this world's surface from orbit to use its lenses.")
				return
			_set_role(cap_role if ColonyTutorial.is_simulation() or _role != cap_role else "")
			ColonyTutorial.note("wind_lens_open")
			_set_lens_menu(false))
		b.disabled = not ColonyTutorial.permits_lens_input(role)
		if not GameState.is_scanned(current_data.seed):
			b.modulate = Color(0.5, 0.5, 0.55, 0.6)   # locked until the surface is scanned
		b.set_meta("tint", tint)
		var tip := "Where %s thrives here:\n%s\n\nOn a painted feature: %s  //  within %d km of one: %s." % [
			String(info["label"]).to_lower(), FeatureMap.role_features_text(role),
			Economy.mult_text(1.0 + Balance.cfg.terrain_on_bonus), int(Balance.cfg.terrain_near_km),
			Economy.mult_text(1.0 + Balance.cfg.terrain_near_bonus)]
		b.mouse_entered.connect(func() -> void: TooltipManager.show_tip(String(info["label"]), tip))
		b.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		_lens_buttons[role] = b
		list.add_child(b)
	for c in list.get_children():
		(c as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# the one button: shows the lens that is on, opens / closes the menu
	_lens_main = Button.new()
	UIStyle.style_button(_lens_main, UIStyle.DEFAULT)   # like every other button
	_lens_main.text = "NORMAL"
	_lens_main.size_flags_horizontal = Control.SIZE_SHRINK_END   # stays put as the wider menu opens
	_lens_main.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		if not _lens_menu_open:
			TooltipManager.show_tip("Lens", "Pick a lens: where each role thrives on this world."))
	_lens_main.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())
	_lens_main.pressed.connect(func() -> void:
		AudioManager.play("click")
		_set_lens_menu(not _lens_menu_open))
	if ColonyTutorial.is_simulation():
		var next_lens := String(ColonyTutorial.LENSES.get(ColonyTutorial.step(), "energy"))
		if ColonyTutorial.step() == "wind_lens_close":
			next_lens = ""
		_lens_main.disabled = not ColonyTutorial.permits_lens_input(next_lens)
	# top row: [orbit toggle] [LENS], right-aligned so the button stays put
	_lens_top = HBoxContainer.new()
	_lens_top.alignment = BoxContainer.ALIGNMENT_END
	_lens_top.add_theme_constant_override("separation", 4)
	_lens_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lens_top.size_flags_horizontal = Control.SIZE_SHRINK_END
	_lens_top.add_child(_lens_main)
	row.add_child(_lens_top)
	row.move_child(_lens_top, 0)
	# in the HUD's top layer (the resource bar's), freed with this view
	var bar := HUDManager.credits_panel
	var host: Node = bar.get_parent() if bar != null and is_instance_valid(bar) and bar.get_parent() != null else cont
	host.add_child(row)
	row.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	row.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	row.grow_vertical = Control.GROW_DIRECTION_END
	if host != cont:
		tree_exiting.connect(row.queue_free)
	row.tree_exiting.connect(func() -> void:
		var rb := HUDManager.credits_panel
		if _lens_bar == row and rb != null and is_instance_valid(rb):
			rb.right_reserve = 0.0)
	_lens_bar = row
	_mount_orbit_toggle()
	_style_lens_bar()
	_place_lens_bar()
	if ColonyTutorial.is_simulation():
		var step := ColonyTutorial.step()
		var saved_lens := ""
		if ColonyTutorial.lens_selected() and ColonyTutorial.host(current_data, step) == null:
			saved_lens = String(ColonyTutorial.LENSES[step])
		if step == "wind_lens_close" and not ColonyTutorial._noted(step):
			saved_lens = "energy"
		if not saved_lens.is_empty() and _role != saved_lens:
			_set_role(saved_lens)

## The lens button sits at the right end of the resource bar, just left of the
## calendar (in the room the bar keeps for it), centred on its height; the lens
## colour key stays at the bottom of the view, above the news.
const LENS_BAR_MARGIN := 30.0   # the colour key clears the news crawl (NewsFeed.HEIGHT)
const LENS_BAR_RIGHT := 6.0     # gap to the calendar (or the screen's right edge)

func _place_lens_bar() -> void:
	if _lens_bar == null or not is_instance_valid(_lens_bar):
		return
	var bar_h := 0.0
	var bar := HUDManager.credits_panel
	if bar != null and is_instance_valid(bar):
		bar_h = bar.size.y
	var btn_h := _lens_main.get_combined_minimum_size().y if is_instance_valid(_lens_main) else 0.0
	var w := _lens_bar.get_combined_minimum_size().x
	var right := 0.0   # from the screen's right edge
	if bar != null and is_instance_valid(bar):   # the bar keeps room for it, left of the calendar
		var top_w := _lens_top.get_combined_minimum_size().x if _lens_top != null and is_instance_valid(_lens_top) else w
		bar.right_reserve = LENS_BAR_RIGHT + top_w
		if not bar.reserve_moved.is_connected(_place_lens_bar):
			bar.reserve_moved.connect(_place_lens_bar)
		right = bar.reserve_right()
	_lens_bar.offset_right = -right
	_lens_bar.offset_left = -right - w
	_lens_bar.offset_top = maxf(0.0, (bar_h - btn_h) * 0.5)
	_lens_bar.offset_bottom = _lens_bar.offset_top + _lens_bar.get_combined_minimum_size().y
	_place_lens_legend()
	_fade_lens_ui()

## The calendar keeps left of the lens row as it grows (the Orbit toggle joins
## it later: 10.11, the calendar sat under it).
var _bar_reserve_w := -1.0

func _sync_bar_reserve() -> void:
	if _lens_bar == null or not is_instance_valid(_lens_bar) or _lens_top == null or not is_instance_valid(_lens_top):
		return
	var w := _lens_top.get_combined_minimum_size().x
	if absf(w - _bar_reserve_w) < 0.5:
		return
	_bar_reserve_w = w
	var bar := HUDManager.credits_panel
	if bar != null and is_instance_valid(bar):
		bar.right_reserve = LENS_BAR_RIGHT + w
	_place_lens_bar()

const LENS_LEGEND_GAP := 6.0

func _place_lens_legend() -> void:
	if not is_instance_valid(_lens_legend):
		return
	var row := _lens_legend as Control
	var h := row.get_combined_minimum_size().y
	row.offset_bottom = -LENS_BAR_MARGIN
	row.offset_top = row.offset_bottom - h

## The lens button lives in the HUD's top layer, which sits over the Upgrade
## Tree: it hides while the tree is open (the colour key with it).
func _fade_lens_ui() -> void:
	for c in [_lens_bar, _lens_legend]:   # untyped: either may be a freed node
		if is_instance_valid(c):
			(c as Control).visible = not SkillTreeView.is_open
	if SkillTreeView.is_open and _lens_menu_open:
		_set_lens_menu(false)

## Orbital surface scan (11.11: a sonar over the surface): a tilted plane sweeps
## the globe, and its cut is drawn as a ring hugging the sphere. Where it passes,
## the land under it lights up in its geography's lens colour and fades; a thin
## lat / lon grid stays on the scanned side; pings ripple out behind the ring.
## Everything is placed by lon / lat, so it stays on the surface as the globe
## turns. Then the role lenses of this world work (GameState.scanned_bodies).
var _scan_fx: Dictionary = {}
var _scan_canvas: Control = null
const SCAN_SEC := 3.4
const SCAN_TILT := 0.6          # rad the sweeping plane leans towards the viewer
const SCAN_GLOW := 0.32         # how far behind the ring (plane units) the land stays lit
const SCAN_GRID := 48           # sample points across the disc, per side
const SCAN_PING_SEC := 0.45
const SCAN_COL := Color(0.55, 1.0, 0.85)

func _start_surface_scan(data: PlanetData) -> void:
	if data == null or GameState.is_scanned(data.seed) or not _scan_fx.is_empty():
		return
	AudioManager.play("survey")
	_set_zoom_target(ZOOM_MIN, Vector2.INF)
	# the land on the visible side, by lon / lat, with the colour it lights up in
	var pts: Array = []
	for iy in SCAN_GRID:
		for ix in SCAN_GRID:
			var d := Vector2((float(ix) + 0.5) / SCAN_GRID * 2.0 - 1.0, (float(iy) + 0.5) / SCAN_GRID * 2.0 - 1.0)
			if d.length_squared() >= 0.97:
				continue
			var ll: Vector2 = planet_renderer.view_to_lonlat(Vector3(d.x, d.y, sqrt(1.0 - d.length_squared())))
			var m := FeatureMap.mask_at(data.seed, ll.x, ll.y)
			if m == 0:
				continue
			var col := Color(0.0, 0.0, 0.0, 0.0)
			for f in FeatureMap.IDS.size():
				if f == FeatureMap.F.WIND or f == FeatureMap.F.PLAIN or not (m & (1 << f)):
					continue
				col = FeatureMap.feature_color(FeatureMap.IDS[f])
				break
			if col.a == 0.0:
				col = Color(SCAN_COL, 0.55)   # plain land: the scanner's own colour, softer
			pts.append([ll, col])
	_scan_fx = {"t": 0.0, "seed": data.seed, "pts": pts, "pings": [], "next_ping": 0.3}
	if _scan_canvas == null or not is_instance_valid(_scan_canvas):
		_scan_canvas = Control.new()
		_scan_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_scan_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_scan_canvas.z_index = 45
		_scan_canvas.draw.connect(_draw_surface_scan)
		(planet_renderer.get_parent() as Control).add_child(_scan_canvas)

func _tick_surface_scan(delta: float) -> void:
	if _scan_fx.is_empty():
		return
	_scan_fx["t"] = float(_scan_fx["t"]) + delta
	# pings: now and then a ripple from a lit spot just behind the ring
	var t := float(_scan_fx["t"])
	if t >= float(_scan_fx["next_ping"]) and t < SCAN_SEC - 0.3:
		_scan_fx["next_ping"] = t + SCAN_PING_SEC
		var s := _scan_front(t)
		var n := _scan_normal()
		var best: Array = []
		for p: Array in _scan_fx["pts"]:
			var v: Vector3 = planet_renderer.lonlat_to_view((p[0] as Vector2).x, (p[0] as Vector2).y)
			var behind := s - n.dot(v)
			if v.z > 0.2 and behind > 0.02 and behind < 0.12 and (p[1] as Color).a > 0.9:
				best = p
				if randf() < 0.35:
					break
		if not best.is_empty():
			(_scan_fx["pings"] as Array).append({"ll": best[0], "col": best[1], "t0": t})
			AudioManager.play("tick", -10.0)
	if is_instance_valid(_scan_canvas):
		_scan_canvas.queue_redraw()
	if float(_scan_fx["t"]) >= SCAN_SEC:
		var seed_val: int = _scan_fx["seed"]
		_scan_fx = {}
		if is_instance_valid(_scan_canvas):
			_scan_canvas.queue_redraw()
		GameState.scanned_bodies[seed_val] = true
		if ColonyTutorial.is_simulation() and seed_val == GameState.home_planet_seed:
			AudioManager.process_done()
			_refresh_colony_course()
			GameState.save()
			return
		# a newly scanned world draws its trait: pick one of three (PlanetTags)
		var scanned := GameState.get_planet_data(seed_val)
		if scanned != null and PlanetTags.traits_of(seed_val).is_empty() and PlanetTags.offers_of(seed_val).is_empty():
			PlanetTags.queue_offer(scanned)
			GameOverlays.open_trait_picker(self, seed_val)
		_refresh_excavation_sites()
		GameState.save()
		AudioManager.process_done()
		_show_unlock_toast("Surface scanned", "Pick a lens at the bottom (Energy, Production …) and hover the surface to see what each spot gives.")
		_rebuild_lens_bar()
		_refresh_active_panel()

## The sweeping plane: its normal (view space, leaning towards the viewer) and
## where it stands at time t (n · v = s; from the left limb to the right).
func _scan_normal() -> Vector3:
	return Vector3(cos(SCAN_TILT), 0.0, -sin(SCAN_TILT))

func _scan_front(t: float) -> float:
	var k := clampf(t / SCAN_SEC, 0.0, 1.0)
	k = k * k * (3.0 - 2.0 * k)   # eases in and out
	return lerpf(-1.05, 1.05, k)

func _draw_surface_scan() -> void:
	if _scan_fx.is_empty():
		return
	var cv := _scan_canvas
	var t := float(_scan_fx["t"])
	var c := planet_renderer.global_position + planet_renderer.size * 0.5 - cv.get_global_rect().position
	var r := float(planet_renderer._planet_radius_px)
	var n := _scan_normal()
	var s := _scan_front(t)
	var fade := clampf((SCAN_SEC - t) / 0.4, 0.0, 1.0)   # everything eases out at the end
	var to_screen := func(v: Vector3) -> Vector2: return c + Vector2(v.x, v.y) * r
	# the scanned side keeps a faint lat / lon grid on the surface
	var grid_col := Color(SCAN_COL, 0.10 * fade)
	for lat_i in range(-4, 5):
		_scan_line(cv, to_screen, n, s, grid_col, func(u: float) -> Vector2:
			return Vector2(u * TAU, float(lat_i) * PI / 10.0))
	for lon_i in 12:
		_scan_line(cv, to_screen, n, s, grid_col, func(u: float) -> Vector2:
			return Vector2(float(lon_i) * TAU / 12.0, lerpf(-1.4, 1.4, u)))
	# the land lit by the pass, fading behind the ring
	var px := maxf(2.0, roundf(r / SCAN_GRID * 1.6))
	for p: Array in _scan_fx["pts"]:
		var ll: Vector2 = p[0]
		var v: Vector3 = planet_renderer.lonlat_to_view(ll.x, ll.y)
		if v.z <= 0.0:
			continue
		var behind := s - n.dot(v)
		if behind <= 0.0 or behind > SCAN_GLOW:
			continue
		var a := (1.0 - behind / SCAN_GLOW)
		var col: Color = p[1]
		var sp: Vector2 = to_screen.call(v)
		cv.draw_rect(Rect2(sp - Vector2(px, px) * 0.5, Vector2(px, px)), Color(col, col.a * a * a * 0.85 * fade))
	# the ring: the plane's cut through the sphere, front side only
	var rr := sqrt(maxf(0.0, 1.0 - s * s))
	if rr > 0.001:
		var u := Vector3(0.0, 1.0, 0.0)
		var w := n.cross(u).normalized()
		var block := maxf(2.0, roundf(r / 90.0))
		for i in 160:
			var th := TAU * float(i) / 160.0
			var v := n * s + (u * cos(th) + w * sin(th)) * rr
			if v.z <= 0.0:
				continue
			var sp: Vector2 = to_screen.call(v)
			var lim := clampf(v.z * 3.0, 0.25, 1.0)   # dimmer towards the limb
			cv.draw_rect(Rect2(sp - Vector2(block, block) * 0.5, Vector2(block, block)), Color(SCAN_COL, 0.9 * lim * fade))
			cv.draw_rect(Rect2(sp - Vector2(block, block) * 1.5, Vector2(block, block) * 3.0), Color(SCAN_COL, 0.10 * lim * fade))
	# pings: rings that grow on the surface's screen spot and fade
	for pg: Dictionary in _scan_fx["pings"]:
		var age := t - float(pg["t0"])
		if age > 0.9:
			continue
		var v: Vector3 = planet_renderer.lonlat_to_view((pg["ll"] as Vector2).x, (pg["ll"] as Vector2).y)
		if v.z <= 0.0:
			continue
		var sp: Vector2 = to_screen.call(v)
		var col: Color = pg["col"]
		cv.draw_arc(sp, 3.0 + age * r * 0.12, 0.0, TAU, 28, Color(col, (1.0 - age / 0.9) * 0.8 * fade), 1.5)

## A surface line (lon / lat along u in 0..1), drawn where it is on the front of
## the globe and on the scanned side of the ring.
func _scan_line(cv: Control, to_screen: Callable, n: Vector3, s: float, col: Color, at: Callable) -> void:
	var prev := Vector2.INF
	for i in 49:
		var ll: Vector2 = at.call(float(i) / 48.0)
		var v: Vector3 = planet_renderer.lonlat_to_view(ll.x, ll.y)
		if v.z <= 0.05 or n.dot(v) > s:
			prev = Vector2.INF
			continue
		var sp: Vector2 = to_screen.call(v)
		if prev.is_finite():
			cv.draw_line(prev, sp, col, 1.0)
		prev = sp

func _style_lens_bar() -> void:
	# the lens that's on is Neutral (selection), the rest Default
	for role: String in _lens_buttons:
		var b: IconButton = _lens_buttons[role]
		b.variant = IconButton.Variant.NEUTRAL if role == _role else IconButton.Variant.DEFAULT
	# the one button names the lens that's on (no "LENS": the menu says it)
	if _lens_main != null and is_instance_valid(_lens_main):
		var on := Narrative.ui("course.normal") if _role == "" else Narrative.ui("lens." + _role).to_upper()
		_lens_main.text = on   # just the lens that's on
		# a lens on reads as selected (Neutral), like the lenses in its menu
		_lens_main.theme_type_variation = UIStyle.DEFAULT if _role == "" else UIStyle.NEUTRAL

# ── Lens menu ─────────────────────────────────────────────────────────────────
# Drops down under the lens button: the card grows down out of the button
# while it fades in, then the lenses come in one by one from the top, each
# settling down a little. Closing runs it backwards, quicker. Closes on a pick, on the button,
# on a click anywhere else, or on Esc.

const LENS_MENU_IN_SEC := 0.22
const LENS_MENU_OUT_SEC := 0.14
const LENS_ITEM_STEP := 0.035   # between one lens and the next
const LENS_ITEM_RISE := 8.0     # px each lens drops as it comes in

func _set_lens_menu(open: bool) -> void:
	if _lens_menu == null or not is_instance_valid(_lens_menu) or open == _lens_menu_open:
		return
	_lens_menu_open = open
	if _lens_menu_tw != null and _lens_menu_tw.is_valid():
		_lens_menu_tw.kill()
	var items: Array = (_lens_menu.get_child(0) as Control).get_children()
	# top (next to the button) first
	if open:
		_lens_menu.visible = true
		_place_lens_bar()
		_lens_menu.scale = Vector2(1.0, 0.6)
		_lens_menu.modulate.a = 0.0
		for c in items:
			(c as Control).modulate.a = 0.0
		_lens_menu_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_lens_menu_tw.tween_method(_lens_menu_grow, 0.6, 1.0, LENS_MENU_IN_SEC)
		_lens_menu_tw.tween_property(_lens_menu, "modulate:a", 1.0, LENS_MENU_IN_SEC)
		for i in items.size():
			var c := items[i] as Control
			var delay := 0.06 + i * LENS_ITEM_STEP
			_lens_menu_tw.tween_property(c, "modulate:a", 1.0, LENS_MENU_IN_SEC).set_delay(delay)
			var wc: WeakRef = weakref(c)   # the item may be freed mid-tween
			_lens_menu_tw.tween_method(func(k: float) -> void:
				var item := wc.get_ref() as Control
				if item != null:
					item.offset_transform_position = Vector2(0.0, -(1.0 - k) * LENS_ITEM_RISE),
				0.0, 1.0, LENS_MENU_IN_SEC).set_delay(delay)
	else:
		_lens_menu_tw = create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
		_lens_menu_tw.tween_method(_lens_menu_grow, 1.0, 0.6, LENS_MENU_OUT_SEC)
		_lens_menu_tw.tween_property(_lens_menu, "modulate:a", 0.0, LENS_MENU_OUT_SEC)
		_lens_menu_tw.chain().tween_callback(func() -> void:
			if is_instance_valid(_lens_menu) and not _lens_menu_open:
				_lens_menu.visible = false
				_lens_menu.scale = Vector2.ONE
				_place_lens_bar())

## The card's height scale, grown from its top edge, under the button (the size
## is only known once laid out, so the pivot is set each step).
func _lens_menu_grow(k: float) -> void:
	if not is_instance_valid(_lens_menu):
		return
	_lens_menu.pivot_offset = Vector2(_lens_menu.size.x * 0.5, 0.0)
	_lens_menu.scale = Vector2(1.0, k)

## Closes the lens menu on a click outside it (or on its button, which toggles
## it itself) and on Esc. Returns true when it ate the event.
func _lens_menu_input(event: InputEvent) -> bool:
	if not _lens_menu_open:
		return false
	if event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		_set_lens_menu(false)
		return true
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
			and (event as InputEventJoypadButton).button_index == JOY_BUTTON_B:
		AudioManager.play("click")
		_set_lens_menu(false)
		return true
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var at := (event as InputEventMouseButton).global_position
		var on_menu := is_instance_valid(_lens_menu) and _lens_menu.get_global_rect().has_point(at)
		var on_btn := is_instance_valid(_lens_main) and _lens_main.get_global_rect().has_point(at)
		if not on_menu and not on_btn:
			_set_lens_menu(false)   # the click still goes through
	return false

## Centre of the controller Quick Command wheel (PadScheme): the planet.
func pad_radial_center() -> Vector2:
	if planet_renderer != null and is_instance_valid(planet_renderer):
		return planet_renderer.get_global_rect().get_center()
	return get_viewport().get_visible_rect().size * 0.5

## Cycles between the home world and its moons (controller Select + LB).
func cycle_celestial_body(step: int = 1) -> bool:
	if _is_placing_site() or _naming_open or GameState.showcase_mode or ColonyTutorial.is_simulation():
		AudioManager.play("denied")
		return false
	var home := GameState.get_home_planet()
	if home == null:
		return false
	if not GameState.can_view_moon():   # the Moon opens with the Lunar Program
		AudioManager.play("denied")
		_show_unlock_toast("Moon locked", "Unlock the Lunar Program to visit the Moon.")
		return false
	var bodies: Array = [home]
	bodies.append_array(home.moons)
	if bodies.size() <= 1:
		AudioManager.play("error")
		return false
	var cur := 0
	if current_data != null:
		for k in bodies.size():
			if (bodies[k] as PlanetData).seed == current_data.seed:
				cur = k
				break
	var next_idx := posmod(cur + step, bodies.size())
	var pd: PlanetData = bodies[next_idx]
	AudioManager.play("click")
	focus_news_location({"seed": pd.seed})
	return true

## Cycles surface lenses with LB / RB when aiming on the globe (LB + RB together resets to Normal).
func _cycle_lens_pad(device: int, step: int) -> bool:
	if ColonyTutorial.is_simulation():
		return false
	if current_data == null or not FeatureMap.has_map(current_data.seed):
		return false
	if not GameState.is_scanned(current_data.seed):
		AudioManager.play("error")
		_show_unlock_toast("Not scanned yet", "Scan this world's surface from orbit to use its lenses.")
		return true
	if Input.is_joy_button_pressed(device, JOY_BUTTON_LEFT_SHOULDER) \
			and Input.is_joy_button_pressed(device, JOY_BUTTON_RIGHT_SHOULDER):
		if _role != "":
			AudioManager.play("click")
			_set_role("")
			_set_lens_menu(false)
		return true
	var cycle: Array[String] = [""]
	for r_key in FeatureMap.ROLES.keys():
		cycle.append(String(r_key))
	var cur := cycle.find(_role)
	if cur < 0:
		cur = 0
	var next_role := cycle[posmod(cur + step, cycle.size())]
	AudioManager.play("click")
	_set_role(next_role)
	_set_lens_menu(false)
	return true

## Number keys 1..5 toggle the 5 surface lenses (Energy, Population, Production,
## Science, Commercial); 0 or ` returns to Normal.
## Shift + 1 / 2 / 3 …: the home world, then its moons (10.11: the keys had no
## way to the Moon). The body in view needs nothing.
func _try_body_hotkey(ke: InputEventKey) -> bool:
	if ColonyTutorial.is_simulation():
		return false
	if not ke.shift_pressed or ke.ctrl_pressed or ke.meta_pressed or _is_placing_site() or _naming_open:
		return false
	var pk := ke.physical_keycode if ke.physical_keycode != KEY_NONE else ke.keycode
	if pk < KEY_1 or pk > KEY_9:
		return false
	var home := GameState.get_home_planet()
	if home == null:
		return false
	var bodies: Array = [home]
	bodies.append_array(home.moons)
	var i := int(pk - KEY_1)
	if i >= bodies.size():
		AudioManager.play("error")
		return true
	var pd: PlanetData = bodies[i]
	if current_data != null and pd.seed == current_data.seed:
		return true
	focus_news_location({"seed": pd.seed})
	return true

func _try_lens_hotkey(ke: InputEventKey) -> bool:
	if ColonyTutorial.is_simulation():
		return false
	if current_data == null or not FeatureMap.has_map(current_data.seed):
		return false
	var k := ke.keycode if ke.keycode != KEY_NONE else ke.physical_keycode
	var pk := ke.physical_keycode if ke.physical_keycode != KEY_NONE else ke.keycode
	if k == KEY_0 or k == KEY_KP_0 or pk == KEY_0 or pk == KEY_QUOTELEFT:
		if _role != "":
			AudioManager.play("click")
			_set_role("")
			_set_lens_menu(false)
		return true
	var idx := -1
	if k == KEY_1 or k == KEY_KP_1 or pk == KEY_1:
		idx = 0
	elif k == KEY_2 or k == KEY_KP_2 or pk == KEY_2:
		idx = 1
	elif k == KEY_3 or k == KEY_KP_3 or pk == KEY_3:
		idx = 2
	elif k == KEY_4 or k == KEY_KP_4 or pk == KEY_4:
		idx = 3
	elif k == KEY_5 or k == KEY_KP_5 or pk == KEY_5:
		idx = 4
	if idx < 0:
		return false
	var roles := FeatureMap.ROLES.keys()
	if idx >= roles.size():
		return false
	if not GameState.is_scanned(current_data.seed):
		AudioManager.play("error")
		_show_unlock_toast("Not scanned yet", "Scan this world's surface from orbit to use its lenses.")
		return true
	var target_role := String(roles[idx])
	AudioManager.play("click")
	_set_role("" if _role == target_role else target_role)
	_set_lens_menu(false)
	return true

## With a lens on, hovering the globe tells what that spot gives the role:
## "Production here  +30%" and the features behind it (on them full, near half).
var _lens_tip_cell := ""
var _lens_tip_title := ""
func _tick_lens_tip() -> void:
	var mouse := (planet_renderer.global_position + planet_renderer.size * 0.5) \
		if (_world_cursor_active and planet_renderer != null) else get_viewport().get_mouse_position()
	var hit := {"hit": false}
	# nothing from another screen on top (the Upgrade Tree, an overlay) may let
	# the lens talk through it (playtest 30.10)
	var hov := get_viewport().gui_get_hovered_control()
	var covered := not _world_cursor_active and hov != null and hov != self and not is_ancestor_of(hov)
	# with no lens on, the same hover names the geography under the mouse
	# (playtest 30.10: the plain map must tell Mountain, Plain, Rift … apart)
	# the plain map names its geography only while Alt is held (playtest 31.10:
	# a tip always under the mouse got in the way); a lens always explains
	if not _is_placing_site() and current_data != null and _is_over_planet_area(mouse) \
			and not covered and poi_layer._hovered_index < 0 and poi_layer._hover_site.is_empty() \
			and not TutorialManager.is_narrating() \
			and GameState.is_scanned(current_data.seed) \
			and (_role != "" or Input.is_key_pressed(KEY_ALT) or _pad_inspect == PadInspect.OVERVIEW):
		hit = _screen_to_lonlat(mouse)
	if not hit["hit"]:
		if _lens_tip_cell != "":
			_lens_tip_cell = ""
			if _world_cursor_active:
				TooltipManager.clear_focus_point()
			# only our own tip: the mouse may have moved onto a button with its own
			if TooltipManager.shown_title() == _lens_tip_title.to_upper():
				TooltipManager.hide_tip()
		return
	if _world_cursor_active:
		TooltipManager.set_focus_point(mouse)
	else:
		TooltipManager.clear_focus_point()
	var cell := "%s|%d,%d" % [_role, roundi(rad_to_deg(hit["lon"]) * 2.0), roundi(rad_to_deg(hit["lat"]) * 2.0)]
	if cell == _lens_tip_cell:
		return
	_lens_tip_cell = cell
	if _role == "":
		var here := FeatureMap.shares(current_data, hit["lon"], hit["lat"])
		var names: Array[String] = []
		for fid: String in FeatureMap.CATALOGUE:
			if float(here.get(fid, 0.0)) >= 1.0:
				names.append("[color=#%s]■[/color] %s" % [FeatureMap.feature_color(fid).to_html(false), FeatureMap.feature_label(fid)])
		if names.is_empty():
			if TooltipManager.shown_title() == "GEOGRAPHY":
				TooltipManager.hide_tip()
			return
		_lens_tip_title = "Geography"
		TooltipManager.show_tip(_lens_tip_title, "\n".join(names) + "\n\nPick a lens below to see what each one boosts.")
		return
	var info: Dictionary = FeatureMap.ROLES[_role]
	var site := FeatureMap.shares(current_data, hit["lon"], hit["lat"])
	var fam: String = info["family"]
	var total := FeatureMap.bonus_for(site, fam)
	var lines: Array[String] = []
	for fid: String in FeatureMap.CATALOGUE:
		if not site.has(fid):
			continue
		var share := float(site[fid])
		var base := FeatureMap.feature_base_bonus(fid, fam, share)
		if base > 0.004:
			lines.append("%s %s  +%s%%" % ["On" if share >= 1.0 else "Near",
				FeatureMap.feature_label(fid), _pct(base)])
			var extra := base * (SkillTree.get_feature_mult(fid) - 1.0)
			if extra > 0.0005:
				lines.append("  %s Specialisation  +%s%%" % [FeatureMap.feature_name(fid), _pct(extra)])
	var label := Narrative.ui("lens." + _role)
	var head := Narrative.ui("course.site_no_bonus", {"name": label}) if total <= 0.004 \
		else Narrative.ui("course.site_bonus", {"name": label}) + "  " + Economy.mult_text(1.0 + total)
	if not lines.is_empty():
		head += "\n\n" + "\n".join(lines)
	var role_def_id := int(ColonyTutorial.DISTRICTS.get(_role, -1))
	if role_def_id >= 0:
		var def := DistrictDef.find(role_def_id as DistrictDef.Type)
		var terrain := TerrainSampler.sample(current_data, hit["lon"], hit["lat"])
		var probe := _site_probe(def, {}, bool(terrain["coastal"]), int(terrain["terrain"]), hit["lon"], hit["lat"])
		var buildings := _site_building_rows(def, probe)
		if not buildings.is_empty():
			var choices: PackedStringArray = []
			for row: Array in buildings:
				choices.append(String(row[0]))
			head += "\n\n" + Narrative.ui("lens.site_buildings") + "\n" + "\n".join(choices)
	_lens_tip_title = Narrative.ui("lens.title", {"name": label})
	TooltipManager.show_tip(_lens_tip_title, head)

## Shows one role's overlay ("" = none).
func _set_role(role: String) -> void:
	if not ColonyTutorial.lens_open(role):
		return
	_role = role
	_refresh_lens()
	if ColonyTutorial.note_lens(role):
		if ColonyTutorial.is_simulation() and is_instance_valid(_lens_main):
			_lens_main.disabled = true
		_refresh_active_panel()
		GameState.save()

## Pushes the current role overlay to the planet shader.
## Colour key of the open lens, just above the lens bar: one swatch per feature.
var _lens_legend: Control = null

func _refresh_lens_legend() -> void:
	if _lens_legend != null and is_instance_valid(_lens_legend):
		_lens_legend.queue_free()
	_lens_legend = null
	if _role == "" or _lens_bar == null or not is_instance_valid(_lens_bar):
		return
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	row.z_index = 50
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for e: Array in FeatureMap.role_legend(_role):
		var sw := ColorRect.new()
		sw.color = e[1]
		sw.custom_minimum_size = Vector2(10, 10)
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		l.text = String(e[0])
		l.add_theme_font_size_override("font_size", 10)
		l.add_theme_color_override("font_color", (e[1] as Color).lightened(0.2))
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		l.add_theme_constant_override("outline_size", 3)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sw)
		row.add_child(l)
	(planet_renderer.get_parent() as Control).add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 0)
	row.grow_horizontal = Control.GROW_DIRECTION_BOTH
	row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_lens_legend = row
	_place_lens_bar()

func _refresh_lens() -> void:
	_style_lens_bar()
	_refresh_lens_legend()
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null:
		return
	var tex: ImageTexture = null
	if current_data != null and _role != "":
		tex = FeatureMap.role_texture(current_data.seed, _role)
	mat.set_shader_parameter("lens_tex", tex)
	mat.set_shader_parameter("lens_alpha", 1.0 if tex != null else 0.0)
	mat.set_shader_parameter("wind_vis", 1.0 if _role == "energy" and SkillTree.is_unlocked("wind_power") else 0.0)
	var wind_tex: ImageTexture = FeatureMap.wind_texture(current_data.seed) if current_data != null else null
	mat.set_shader_parameter("wind_tex", wind_tex)
	mat.set_shader_parameter("wind_on", 1.0 if wind_tex != null else 0.0)
	mat.set_shader_parameter("feature_strength", _feature_strength())

# ── Side panel slide ──────────────────────────────────────────────────────────

func _build_panel_toggle() -> void:
	# just the arrow: no background, no stroke
	var btn := Button.new()
	btn.text = "‹"
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_font_size_override("font_size", PANEL_TOGGLE_FONT)
	btn.z_index = 201
	btn.z_as_relative = false
	btn.tooltip_text = ""
	btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	btn.mouse_exited.connect(func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	btn.pressed.connect(func() -> void:
		AudioManager.play("click")
		_set_panel_open(not _panel_open))
	add_child(btn)
	_panel_toggle_btn = btn
	($SidePanel as Control).resized.connect(_place_panel_toggle)   # window resized
	_apply_panel_t(_panel_t)

const PANEL_TOGGLE_FONT := 20
const PANEL_TOGGLE_W := 24.0

## Pins the open/close arrow in the strip left of the panel's stroke (the
## panel never moves, so neither does the arrow), centred vertically.
func _place_panel_toggle() -> void:
	if _panel_toggle_btn == null:
		return
	var stroke_x := LeftPanel.GAP * get_viewport_rect().size.x
	_panel_toggle_btn.anchor_left   = 0.0
	_panel_toggle_btn.anchor_right  = 0.0
	_panel_toggle_btn.anchor_top    = 0.5
	_panel_toggle_btn.anchor_bottom = 0.5
	_panel_toggle_btn.offset_left   = maxf(0.0, stroke_x - PANEL_TOGGLE_W)
	_panel_toggle_btn.offset_right  = stroke_x
	_panel_toggle_btn.offset_top    = -28.0
	_panel_toggle_btn.offset_bottom = 28.0

## Slides the side panel in if it's hidden (used when the player selects something).
func _reveal_panel() -> void:
	# picking something on the map while Trade covers the panel shows what was
	# picked: Trade steps aside (playtest 07.11)
	var sp := get_node_or_null("SidePanel") as LeftPanel
	if sp != null and sp.overlay() is TradePanel:
		sp.close_overlay()
		TradePanel.is_open = false
	if not _panel_open and not GameState.showcase_mode:
		_set_panel_open(true)

func _set_panel_open(open: bool) -> void:
	if open and GameState.showcase_mode:
		return
	_panel_open = open
	if _panel_tween != null and _panel_tween.is_valid():
		_panel_tween.kill()
	_panel_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	_panel_tween.tween_method(_apply_panel_t, _panel_t, 1.0 if open else 0.0, PANEL_SLIDE_SEC)

# ── Overlay transitions (the Upgrade Tree) ───────────────────────────────────
# HUDManager calls these around a full-screen overlay: the left panel closes
# first, then the overlay fades in while the planet eases out a little; when
# it closes, zoom and panel go back to how they were.

const OVERLAY_ZOOM_OUT := 0.85   # zoom factor while the overlay comes in

var _overlay_restore: Dictionary = {}   # {panel_open, zoom} before the overlay

## Closes the left panel; returns how long to wait before the overlay fades in.
func overlay_begin() -> float:
	_overlay_restore = {"panel_open": _panel_open, "zoom": _zoom_target}
	if _panel_open:
		_set_panel_open(false)
		return PANEL_SLIDE_SEC
	return 0.0

var _overlay_zoom_tw: Tween = null
var _overlay_zoom_hold := false   # companions stay hidden until the zoom is back

## As the overlay fades in: a small, slow zoom-out over `sec` (eased in and
## out; past ZOOM_MIN is fine, briefly).
func overlay_zoom_out(sec: float) -> void:
	if _overlay_zoom_tw != null and _overlay_zoom_tw.is_valid():
		_overlay_zoom_tw.kill()
	_zoom_anchor = Vector2.INF
	_overlay_zoom_hold = _zoom_target >= ZOOM_MIN   # only when it wasn't showing them already
	_overlay_zoom_tw = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_overlay_zoom_tw.tween_method(func(z: float) -> void:
		_zoom_target = z
		_zoom = z   # the tween does the easing; no extra lag on top
		_zoom_vel = 0.0
		_apply_zoom(),
		_zoom_target, _zoom_target * OVERLAY_ZOOM_OUT, sec)

## The overlay closed: zoom and panel as they were.
func overlay_end() -> void:
	if _overlay_restore.is_empty():
		return
	if _overlay_zoom_tw != null and _overlay_zoom_tw.is_valid():
		_overlay_zoom_tw.kill()
	_set_zoom_target(float(_overlay_restore["zoom"]), Vector2.INF)
	if bool(_overlay_restore["panel_open"]):
		_set_panel_open(true)
	_overlay_restore = {}

## Screen x of the side panel's right edge (0 when it's slid away).
## The panel's right edge as a fraction of the screen width (t: 1 open, 0 hidden).
func _panel_edge_frac(t: float) -> float:
	return LeftPanel.edge_frac(t)

## The panel stays put while it opens / closes (its content scrambles away), so
## the tab follows the slide instead: on the panel's right edge when open, by
## its left stroke when closed.
func _panel_right_edge() -> float:
	var vw := get_viewport_rect().size.x
	return maxf(LeftPanel.GAP * vw, _panel_edge_frac(_panel_t) * vw)

## Height of the HUD's resource bar — the side panel starts below it.
func _hud_bar_height() -> float:
	var cp = HUDManager.get("credits_panel")
	if cp != null and is_instance_valid(cp as Node) and (cp as Control).size.y > 4.0:
		return (cp as Control).size.y + 6.0
	return 58.0

## Lays out panel, planet area, toggle tab and HUD for a slide position t (1 = open).
## The panel lives on the left, under the resource bar; the globe fills the rest.
func _apply_panel_t(t: float) -> void:
	_panel_t = t
	($SidePanel as LeftPanel).set_slide(t)   # LeftPanel places itself: same spot in every view
	($PlanetContainer as Control).anchor_left  = _panel_edge_frac(t)
	($PlanetContainer as Control).anchor_right = 1.0
	HUDManager.set_view_area_fraction(1.0 - _panel_edge_frac(t))
	if _panel_toggle_btn != null:
		_panel_toggle_btn.text = "‹" if _panel_open else "›"
		_place_panel_toggle()
	_place_lens_bar()
	if poi_layer != null and is_instance_valid(poi_layer):
		poi_layer.update_screen_positions()   # markers move with the globe this frame

# ── Zoom / pan ────────────────────────────────────────────────────────────────

## True when the point is over the globe area and not over a UI control on top of it.
func _is_over_planet_area(global_pos: Vector2) -> bool:
	var cont := planet_renderer.get_parent() as Control
	if cont == null or not cont.get_global_rect().has_point(global_pos):
		return false
	# Only controls that actually swallow the mouse (panels, buttons…) block it;
	# pass-through HUD layers and the planet itself don't.
	var hovered := get_viewport().gui_get_hovered_control()
	return hovered == null or hovered == planet_renderer or hovered == cont \
		or hovered.mouse_filter != Control.MOUSE_FILTER_STOP \
		or not hovered.get_global_rect().has_point(global_pos)

func _can_hover_excavation(at: Vector2) -> bool:
	if ColonyTutorial.is_simulation() and (ColonyTutorial.step() != "excavation_intro" \
			or not ColonyTutorial.acknowledged() or ColonyTutorial._noted("excavation_intro")):
		return false
	return not _switching_body and not SkillTreeView.is_open and not TradePanel.covers(at) \
		and not StoryDialog.is_open(get_tree()) and not Narrative.is_busy() \
		and _is_over_planet_area(at)

func _set_zoom_target(z: float, anchor: Vector2) -> void:
	if ColonyTutorial.is_simulation() and ColonyTutorial.step() == "turn" and ColonyTutorial.acknowledged() and z > _zoom_target:
		return
	var target := clampf(z, ZOOM_SYSTEM if _system_zoom_ok() else ZOOM_MIN, _zoom_max())
	if not ColonyTutorial.is_simulation() and not is_equal_approx(target, _zoom_target):
		ColonyTutorial.note("zoom")
	_zoom_target = target
	_zoom_anchor = anchor

func _apply_zoom() -> void:
	var mat := planet_renderer.material as ShaderMaterial
	var cont := planet_renderer.get_parent() as Control
	if mat == null or cont == null or cont.size.y <= 0.0:
		return
	# Radius may exceed the rect once zoomed in — the shader just fills the view.
	mat.set_shader_parameter("planet_radius", _base_radius * _zoom * cont.size.y / planet_renderer.size.y)
	# rivers only show close up: hidden on the whole globe, fade in as you zoom
	mat.set_shader_parameter("river_vis", smoothstep(ZOOM_RIVER_START, ZOOM_RIVER_FULL, _zoom))
	# Orbits and rings grow with the planet; keep them out of the HUD while zoomed.
	cont.clip_contents = _zoom > ZOOM_MIN + 0.001
	_update_aspect()
	planet_renderer._update_radius()

## The zoom eases in and out on a spring (Spring): ~90% of the way in 2 × this.
const ZOOM_TIME := 0.2
## The globe turning after something it follows (a ship, the lander), same way.
const FOLLOW_TIME := 0.37
var _zoom_vel := 0.0
var _follow_vel := Vector2.ZERO   # rotation, tilt
func _tick_zoom(delta: float) -> void:
	if _zoom == _zoom_target and _zoom_vel == 0.0:
		return
	var prev := _zoom
	var r := Spring.damp(_zoom, _zoom_vel, _zoom_target, ZOOM_TIME, delta)
	_zoom = r.x
	_zoom_vel = r.y
	if Spring.settled(_zoom, _zoom_vel, _zoom_target, 0.001):
		_zoom = _zoom_target
		_zoom_vel = 0.0
	_keep_anchor_fixed(prev, _zoom)
	_apply_zoom()

## Spins/tilts the globe so the surface under the zoom anchor stays roughly under it.
func _keep_anchor_fixed(z0: float, z1: float) -> void:
	if not _zoom_anchor.is_finite() or not _screen_to_lonlat(_zoom_anchor)["hit"]:
		return
	var cont := planet_renderer.get_parent() as Control
	var d: Vector2 = _zoom_anchor - (planet_renderer.global_position + planet_renderer.size * 0.5)
	var r0: float = cont.size.y * _base_radius * z0
	var r1: float = cont.size.y * _base_radius * z1
	var k: float = 1.0 / r0 - 1.0 / r1   # angle the anchor drifts by, per px of offset
	planet_renderer.set_rotation_offset(planet_renderer.get_rotation_offset()
		+ d.x * k / maxf(cos(planet_renderer.tilt), 0.35))
	if not planet_renderer.tilt_locked:
		planet_renderer.set_tilt(planet_renderer.tilt - d.y * k)

func _planet_r_px() -> float:
	var mat := planet_renderer.material as ShaderMaterial
	if mat == null:
		return 0.0
	return planet_renderer.size.y * float(mat.get_shader_parameter("planet_radius"))

## Global screen point → surface point. Returns { hit, lon, lat } (radians).
func _screen_to_lonlat(global_pos: Vector2) -> Dictionary:
	var r := _planet_r_px()
	if r <= 0.0:
		return {"hit": false}
	var center := planet_renderer.global_position + planet_renderer.size * 0.5
	var d := (global_pos - center) / r
	if d.length_squared() > 1.0:
		return {"hit": false}
	var ll: Vector2 = planet_renderer.view_to_lonlat(Vector3(d.x, d.y, sqrt(1.0 - d.length_squared())))
	return {"hit": true, "lon": ll.x, "lat": ll.y}

# ── Manual district placement ─────────────────────────────────────────────────

## `parent` = the City a district is built under; null when founding a City.
## The side panel slides away while placing (more map to aim at) and comes
## back afterwards if it was open.
var _reopen_panel_after_place := false
var _placing_wonder: BuildingDef
var _wonder_district: POIData
var _wonder_force_buy := false

func _is_placing_site() -> bool:
	return _placing_def != null or _placing_wonder != null

func _begin_wonder_placement(def: BuildingDef, district: POIData, planet: PlanetData,
		force_buy := false) -> void:
	if current_data != planet:
		return
	var pp := GameState.get_planet(planet.seed)
	if Economy.building_room(pp, def, district) == 0 or ColonyTutorial.build_limit(planet, district, def.building_id) <= 0:
		AudioManager.play("denied")
		return
	_end_district_placement()
	if is_instance_valid(_dd_layer):
		_dd_layer.queue_free()
	_dd_layer = null
	_active_slot_dropdown = null
	_force_row = {}
	_build_tip_ctx = {}
	TooltipManager.hide_tip()
	var sp := get_node_or_null("SidePanel") as LeftPanel
	if sp != null and sp._nav_active:
		_using_right_stick = true
	_reopen_panel_after_place = _panel_open
	if _panel_open:
		_set_panel_open(false)
	_placing_wonder = def
	_wonder_district = district
	_wonder_force_buy = force_buy
	if CursorManager.keys_mode or _using_right_stick:
		_set_world_cursor(true)
	VAM.start_snapshot(PLACE_SNAPSHOT, &"placement")
	poi_layer.placement_mode = true
	poi_layer.wonder_placement = true
	poi_layer.placement_rings = []
	poi_layer.deselect_all()
	_focus_on_site(district.lon_deg, district.lat_deg)
	var center := planet_renderer.global_position + planet_renderer.size * 0.5
	_set_zoom_target(maxf(_zoom_target, minf(PLACE_ZOOM_MAX, _zoom_max())), center)
	var hint := "Choose a site inside %s  //  Right-click to cancel" % district.shown_name()
	NewsFeed.show_message(PLACE_MSG, planet.planet_name, "PLACE " + def.display_name.to_upper(), hint,
		{"sec": 0.0, "extra": Economy.cost_text(Economy.building_full_cost(pp, def, district.label)), "extra_color": &"neutral_stroke"})

func _wonder_site_block(site: Vector2) -> String:
	var owner := _territory_owner(site.x, site.y)
	if owner < 0 or _territories[owner]["poi"] != _wonder_district:
		return "Choose a site inside " + _wonder_district.shown_name()
	var center_gap := TerrainSampler.angular_distance(site.x, site.y,
		deg_to_rad(_wonder_district.lon_deg), deg_to_rad(_wonder_district.lat_deg))
	if center_gap < deg_to_rad(TerrainSampler.territory_radius_deg(current_data, _wonder_district)) * 0.15:
		return "Leave space around the district marker."
	var pp := GameState.get_planet(current_data.seed)
	var block := _placing_wonder.facility_build_block(pp, _wonder_district)
	if block != "":
		return block
	if Economy.building_room(pp, _placing_wonder, _wonder_district) == 0:
		return "No free building slots."
	return ""

func _update_wonder_hover() -> void:
	var mouse := get_viewport().get_mouse_position()
	var aim_center := _world_cursor_active or _using_right_stick
	if aim_center:
		mouse = planet_renderer.global_position + planet_renderer.size * 0.5
	var hit := _screen_to_lonlat(mouse)
	if not hit["hit"] or (not aim_center and not _is_over_planet_area(mouse)):
		poi_layer.clear_ghost()
		return
	var site := Vector2(hit["lon"], hit["lat"])
	var block := _wonder_site_block(site)
	var valid := block.is_empty()
	var caption := "Place Wonder" if valid else block
	var color := UIStyle.color(&"text_bright") if valid else UIStyle.color(&"bad")
	poi_layer.set_ghost(site.x, site.y, valid, _placing_wonder.display_name, [[caption, color]], "wonder")

func _try_place_wonder(global_pos: Vector2) -> void:
	var hit := _screen_to_lonlat(global_pos)
	if not hit["hit"] or not _is_over_planet_area(global_pos):
		return
	var site := Vector2(hit["lon"], hit["lat"])
	var block := _wonder_site_block(site)
	if block != "":
		AudioManager.play("denied")
		return
	var planet := current_data
	var district := _wonder_district
	var def := _placing_wonder
	var pp := GameState.get_planet(planet.seed)
	if ColonyTutorial.build_limit(planet, district, def.building_id) <= 0:
		_end_district_placement()
		return
	var cost := Economy.building_full_cost(pp, def, district.label)
	if not Economy.can_pay(cost):
		if _wonder_force_buy and Economy.free_population(planet, pp) < def.pop_use():
			AudioManager.play("denied")
			_show_unlock_toast("Can't build here yet", "Force Buy needs enough available workers.")
			return
		if not _wonder_force_buy or not Trade.force_buy(cost):
			AudioManager.play("error")
			_show_unlock_toast("Can't build here yet", Economy.cost_block(cost))
			return
	var mats := cost.duplicate()
	mats.erase(Economy.CREDITS)
	if not pp.build_in_district(district, def.building_id, "", float(cost.get(Economy.CREDITS, 0.0)), mats, site):
		AudioManager.play("denied")
		return
	Economy.pay(cost)
	_end_district_placement()
	_on_buildings_queued(planet, def)
	GameState.save()
	_build_district_panel(district, planet)

func _begin_district_placement(def: DistrictDef, parent: POIData = null) -> void:
	if not ColonyTutorial.permits_district(def.id):
		AudioManager.play("denied")
		return
	_end_district_placement()
	# the first City on a world with a lander in orbit is always a landing
	if def.is_system_anchor() and current_data != null and _city_count(current_data) == 0 \
			and GameState.get_planet(current_data.seed).lander_state == 1:
		_lunar_landing = true
	if _panel_open:
		_reopen_panel_after_place = true
		_set_panel_open(false)
	var sp := get_node_or_null("SidePanel")
	if sp != null and bool(sp.get("_nav_active")):
		_using_right_stick = true
	_placing_def = def
	_hover_cell = ""
	# picked with the keys (the mouse is hidden, resting off the globe): aim with
	# the centre cursor, or the spot never shows (10.11: Production placed blind)
	if CursorManager.keys_mode or _using_right_stick:
		_set_world_cursor(true)
	_placing_parent = parent
	VAM.start_snapshot(PLACE_SNAPSHOT, &"placement")
	poi_layer.placement_mode = true
	poi_layer.spacing_deg = TerrainSampler.min_spacing_deg(current_data)
	poi_layer.placement_rings = _placement_rings(def, parent)
	poi_layer.deselect_all()
	CursorManager.set_state(CursorManager.State.NORMAL)
	poi_layer.suggested_sites = []
	if TutorialSites.uses_fixed_course(current_data):
		var site := TutorialSites.course_site(def)
		if site != Vector2.INF:
			poi_layer.suggested_sites = [TutorialSites.marker(site, current_data)]
	else:
		_suggest_guide_site(def, parent)
	_show_place_hint(def)
	# Show where this district type thrives and remember the lens for cancellation.
	var lens := _placement_lens(def)
	if lens != "" and GameState.is_scanned(current_data.seed) and _role != lens:
		_role_before_place = _role
		_set_role(lens)
	_place_zoom_in(def, parent)
	if ColonyTutorial.placement_assisted() and not poi_layer.suggested_sites.is_empty():
		var target: Dictionary = poi_layer.suggested_sites[0]
		_focus_on_site(rad_to_deg(target["lon"]), rad_to_deg(target["lat"]))

## Placing something brings the globe in close (revision 12.11): a district
## turns to its City and zooms until the City's reach fills most of the view;
## a new City just comes a step closer. Never for the Capital.
const PLACE_ZOOM_FILL := 0.36   # the reach's radius, as a share of the view's height
const PLACE_ZOOM_CITY := 1.35
const PLACE_ZOOM_MAX := 3.0
func _place_zoom_in(def: DistrictDef, parent: POIData) -> void:
	if planet_renderer == null or current_data == null or _mandatory_city or _lunar_landing:
		return
	# never for the Capital (revision 12.11): the first City of a world, however
	# its placing began (the opening, the lander, a world's first settlement)
	if def.is_system_anchor() and (_city_count(current_data) == 0 or GameState.onboarding_stage != "done"):
		return
	var center := planet_renderer.global_position + planet_renderer.size * 0.5
	var z := PLACE_ZOOM_CITY
	if parent != null and not def.is_system_anchor():
		_focus_on_site(parent.lon_deg, parent.lat_deg, 0.5)
		var reach := _city_reach_rad(parent.label) + deg_to_rad(SETTLE_BASE_DEG * TerrainSampler.body_scale(current_data))
		z = PLACE_ZOOM_FILL / maxf(_base_radius * sin(minf(reach, PI * 0.5)), 0.01)
	z = clampf(z, ZOOM_MIN, minf(PLACE_ZOOM_MAX, _zoom_max()))
	if z > _zoom_target:   # only ever closer: a player already zoomed in stays there
		_set_zoom_target(z, center)

## The lens of a district type's family ("" = none, e.g. a City).
static func _placement_lens(def: DistrictDef) -> String:
	match def.id:
		DistrictDef.Type.GENERATOR:   return "energy"
		DistrictDef.Type.MINING:      return "production"
		DistrictDef.Type.RESIDENTIAL: return "residential"
		DistrictDef.Type.COMMERCIAL:  return "commercial"
		DistrictDef.Type.SCIENCE:     return "science"
	return ""

## Lens active before placement switched it, or "-" when placement didn't.
var _role_before_place := "-"

func _end_district_placement(placed := false) -> void:
	_hover_cell = ""   # the next placing draws its card at once
	_road_cache.clear()   # roads change once something is placed
	var close_lens := _placing_def != null and (ColonyTutorial.is_simulation() \
		or (placed and not _role.is_empty() and _role == _placement_lens(_placing_def)))
	if close_lens:
		_set_role("")
		_role_before_place = "-"
	elif _role_before_place != "-":
		_set_role(_role_before_place)
		_role_before_place = "-"
	if _reopen_panel_after_place:
		_reopen_panel_after_place = false
		_set_panel_open(true)
	_ghost_road_key = ""
	if poi_layer:
		poi_layer.ghost_roads = []
	if _is_placing_site():
		VAM.stop_snapshot(PLACE_SNAPSHOT, &"placement")
		if _world_cursor_active and Input.get_connected_joypads().is_empty():
			_set_world_cursor(false)   # the keys' aim ends with the placing (a pad keeps R3's)
	_placing_def = null
	_placing_parent = null
	_placing_wonder = null
	_wonder_district = null
	_wonder_force_buy = false
	_moving_poi = null
	if poi_layer:
		poi_layer.placement_mode = false
		poi_layer.wonder_placement = false
		poi_layer.clear_ghost()
		poi_layer.suggested_sites = []
	NewsFeed.clear_message(PLACE_MSG)

## What is being placed, in the objectives card (until placement ends).
func _show_place_hint(def: DistrictDef) -> void:
	var title := "PLACE %s" % def.display_name.to_upper()
	var help := "Click a site on %s  //  Drag to rotate  //  Scroll to zoom  //  Right-click to cancel" \
		% TerrainSampler.placement_label(def.placement)
	var extra := "Cost %s credits" % HUDManager.fmt_credits(DistrictDef.placement_cost(def, current_data, _parent_label()))
	var found_pop := Economy.founding_pop(def, current_data, _parent_label())
	if found_pop > 0:
		extra += "  //  %s workers" % Economy.fmt(found_pop)
	if _lunar_landing:
		title = "CHOOSE THE LANDING SITE"
	if _mandatory_city:
		title = "CHOOSE THE SITE OF YOUR CAPITAL"
		help = "Click a site on %s  //  Drag to rotate  //  Scroll to zoom" \
			% TerrainSampler.placement_label(def.placement)
	if ColonyTutorial.placement_assisted() and not poi_layer.suggested_sites.is_empty():
		help = "Click the marked site  //  Drag to rotate  //  Scroll to zoom"
	NewsFeed.show_message(PLACE_MSG, current_data.planet_name if current_data != null else "Placement",
		title, help, {"sec": 0.0, "extra": extra, "extra_color": &"neutral_stroke"})

## Faint preview of the roads a district placed here would get: to every
## would-be neighbour and to the nearest settlement of its City. Routed without
## committing them, recomputed only when the cursor moves to a new cell.
var _ghost_road_key := ""
## A road route (A*, a sea lane near the coast) is the dear part of the
## placement card (10.11: placing by the sea stuttered): it waits until the
## mouse rests on a spot for ROAD_REST_MS; while it moves the last roads go.
const ROAD_REST_MS := 140
var _road_wait_key := ""
var _road_wait_since := 0
var _road_cache: Dictionary = {}   # "spot>town" -> route, for one placing

func _update_ghost_roads(lon: float, lat: float, neighbors: Array) -> void:
	var key := "%d,%d" % [roundi(rad_to_deg(lon) * 2.0), roundi(rad_to_deg(lat) * 2.0)]
	if key == _ghost_road_key:
		return
	if key != _road_wait_key:
		_road_wait_key = key
		_road_wait_since = Time.get_ticks_msec()
		poi_layer.ghost_roads = []
		return
	if Time.get_ticks_msec() - _road_wait_since < ROAD_REST_MS:
		return
	_ghost_road_key = key
	var out: Array = []
	var net := RoadNetwork.for_planet(current_data)
	if net.is_ready():
		var targets := {}
		for i in neighbors:
			targets[int(i)] = true
		if _placing_parent != null:
			var best := -1
			var best_d := INF
			var n := _lonlat_to_world(lon, lat)
			for i in _city_group(_placing_parent.label):
				var d := acos(clampf(n.dot(_territories[i]["n"]), -1.0, 1.0))
				if d < best_d:
					best_d = d
					best = i
			if best >= 0:
				targets[best] = true
		for i in targets:
			if i >= _territories.size():
				continue
			var pd: POIData = _territories[i]["poi"]
			# found (or not) once per spot and town while placing: coming back costs nothing
			var ck := "%s>%s" % [key, pd.label]
			var r: Dictionary
			if _road_cache.has(ck):
				r = _road_cache[ck]
			else:
				r = net.route(lon, lat, deg_to_rad(pd.lon_deg), deg_to_rad(pd.lat_deg),
					false, _is_sea_site(pd), false)
				_road_cache[ck] = r
			if not r.is_empty():
				out.append(r)
	poi_layer.ghost_roads = out

const HOVER_REFRESH_MS := 250
var _hover_cell := ""
var _hover_at := 0
var _hover_road_args: Array = []   # [lon, lat, neighbours] of the spot the card shows

func _update_placement_hover() -> void:
	if _placing_wonder != null and current_data != null:
		_update_wonder_hover()
		return
	if _placing_def == null or current_data == null:
		return
	if _naming_open:   # naming the spot: it stays marked, its card goes (it sat over the popup, 10.11)
		poi_layer.hide_ghost_card()
		return
	var mouse := (planet_renderer.global_position + planet_renderer.size * 0.5) \
		if (_using_right_stick and planet_renderer != null) else get_viewport().get_mouse_position()
	var hit := _screen_to_lonlat(mouse)
	# the card is built only when the spot changes, or every HOVER_REFRESH_MS
	# (prices, a road waiting to be drawn): it was rebuilt every frame (10.11)
	var cell := "%d,%d" % [roundi(rad_to_deg(float(hit.get("lon", 0.0))) * 20.0),
		roundi(rad_to_deg(float(hit.get("lat", 0.0))) * 20.0)] if hit["hit"] else "-"
	var now := Time.get_ticks_msec()
	if cell == _hover_cell and now - _hover_at < HOVER_REFRESH_MS:
		if _ghost_road_key != _road_wait_key and not _hover_road_args.is_empty():
			_update_ghost_roads(_hover_road_args[0], _hover_road_args[1], _hover_road_args[2])   # the road, once it rests
		return
	_hover_cell = cell
	_hover_at = now
	# a tutorial card covers the planet: no site tooltip through it
	if not hit["hit"] or not _is_over_planet_area(mouse) or TutorialManager.is_narrating():
		poi_layer.clear_ghost()
		return
	var guided_site := _snap_to_tutorial_site(hit)
	var chk := _check_district_site(_placing_def, hit["lon"], hit["lat"])
	if not guided_site:
		chk["ok"] = false
		chk["reason"] = "Build at the marked site"
	if _moving_poi != null:   # the moved settlement and its districts must all fit
		var mb := Settlement.move_site_block(current_data, _moving_poi, Vector2(hit["lon"], hit["lat"]))
		chk["ok"] = mb == ""
		chk["reason"] = mb
	var t: Dictionary = chk["terrain"]
	# the title names the geography the site stands on (the same names the
	# bonus lines use), not the height band (playtest 30.10: "Coast" vs Sea coast)
	var on_names: Array[String] = []
	var here := FeatureMap.shares(current_data, hit["lon"], hit["lat"])
	for fid: String in FeatureMap.CATALOGUE:
		if float(here.get(fid, 0.0)) >= 1.0:
			on_names.append(FeatureMap.feature_name(fid))
	var site_name := " // ".join(on_names) if not on_names.is_empty() else "Open ground"
	var sys := _placement_system_check(_placing_def, hit["lon"], hit["lat"])
	# a spot that can't take it gets no road: from water or a cut-off strip of
	# sand the search finds no way and walks the whole map first (10.11: the
	# stutter by the sea)
	if chk["ok"] and sys["ok"]:
		_hover_road_args = [hit["lon"], hit["lat"], sys["neighbors"]]
		_update_ghost_roads(hit["lon"], hit["lat"], sys["neighbors"])
	else:
		_hover_road_args = []
		_ghost_road_key = ""
		_road_wait_key = ""
		poi_layer.ghost_roads = []
	poi_layer.ghost_card = _placement_card(_placing_def, chk, sys, site_name, hit["lon"], hit["lat"], t)
	poi_layer.set_ghost(hit["lon"], hit["lat"], chk["ok"] and sys["ok"], site_name, [],
		_placing_def.type_key(), sys["neighbors"])

func _find_poi(data: PlanetData, poi_label: String) -> POIData:
	if poi_label == "":
		return null
	for pd: POIData in data.custom_pois:
		if pd.label == poi_label:
			return pd
	return null

func _parent_label() -> String:
	return _placing_parent.label if _placing_parent != null else ""

## Territory index of the City a territory belongs to (itself for a City), or -1.
func _city_index_of(i: int) -> int:
	var pd: POIData = _territories[i]["poi"]
	if pd.is_city():
		return i
	for j in _territories.size():
		if (_territories[j]["poi"] as POIData).label == pd.parent_city:
			return j
	return -1

## Territory indices of a City and every district built under it.
func _city_group(city_label: String) -> Array[int]:
	var out: Array[int] = []
	for i in _territories.size():
		var pd: POIData = _territories[i]["poi"]
		if pd.label == city_label or pd.parent_city == city_label:
			out.append(i)
	return out

## Rules beyond terrain for a new district at (lon, lat). Cities may be founded
## anywhere outside other cities' territory (TerrainSampler.check_site); any
## other district must neighbour its City or one of that City's districts.
## Returns { ok, reason, neighbors: Array[int] (territory indices), anchor: String }.
## Surface cities on a planet.
static func _city_count(data: PlanetData) -> int:
	var n := 0
	for p: POIData in data.custom_pois:
		if p.is_city() and not p.is_orbital():
			n += 1
	return n

## How far beyond its settlements a City's districts may be placed
## (TerrainSampler.city_reach_deg).
func _city_reach_rad(city_label: String) -> float:
	var lv := 1
	if current_data != null:
		var pp := GameState.get_planet(current_data.seed)
		if pp != null:
			lv = pp.district_levels.get(city_label, 1)
	return deg_to_rad(TerrainSampler.city_reach_deg(current_data, lv))

func _placement_system_check(def: DistrictDef, lon: float, lat: float) -> Dictionary:
	var n := _lonlat_to_world(lon, lat)
	var reach := deg_to_rad((SETTLE_BASE_DEG + TerrainSampler.NEIGHBOR_GAP_DEG)
		* TerrainSampler.body_scale(current_data))   # neighbour test
	var neighbors: Array[int] = []
	for i in _territories.size():
		var t: Dictionary = _territories[i]
		if acos(clampf(n.dot(t["n"]), -1.0, 1.0)) <= reach + float(t["r"]):
			neighbors.append(i)
	if def.is_system_anchor() or _placing_parent == null:
		return {"ok": true, "reason": "", "neighbors": neighbors, "anchor": ""}
	var group := _city_group(_placing_parent.label)
	# within the City's reach (grows with the City's level) of any of its settlements
	var city_reach := _city_reach_rad(_placing_parent.label)
	var ok := false
	for i in group:
		var tg: Dictionary = _territories[i]
		if acos(clampf(n.dot(tg["n"]), -1.0, 1.0)) <= city_reach + float(tg["r"]):
			ok = true
			break
	reach = city_reach
	var reason := ""
	if not ok:
		# how far outside the City's reach this spot is
		var best := INF
		for j in group:
			var t: Dictionary = _territories[j]
			best = minf(best, acos(clampf(n.dot(t["n"]), -1.0, 1.0)) - reach - float(t["r"]))
		# short, read at a glance (playtest 31.10)
		reason = "City far: %s" % _surface_km(best) if best < INF else "City far"
	return {"ok": ok, "reason": reason, "neighbors": neighbors, "anchor": _placing_parent.shown_name()}

## Dotted rings shown while placing: a City's no-found zone when founding a City,
## otherwise the reach of the parent City's group. [{lon, lat, r, color}]
func _placement_rings(def: DistrictDef, parent: POIData) -> Array:
	var rings: Array = []
	if current_data == null:
		return rings
	if def.is_system_anchor():
		var city_r := deg_to_rad(TerrainSampler.city_spacing_deg(current_data))
		for pd: POIData in current_data.custom_pois:
			if pd.is_city() and not pd.is_orbital():
				rings.append({"lon": deg_to_rad(pd.lon_deg), "lat": deg_to_rad(pd.lat_deg),
					"r": city_r, "color": Color(1.0, 0.65, 0.30, 0.45)})
	elif parent != null:
		var reach := _city_reach_rad(parent.label)
		for i in _city_group(parent.label):
			var pd: POIData = _territories[i]["poi"]
			rings.append({"lon": deg_to_rad(pd.lon_deg), "lat": deg_to_rad(pd.lat_deg),
				"r": reach + float(_territories[i]["r"]), "color": Color(0.45, 0.85, 1.0, 0.40)})
	return rings

## Angular distance → readable surface distance (same km as the economy, Location.radius_km).
func _surface_km(angle_rad: float) -> String:
	var r := Location.radius_km(current_data) if current_data != null else Balance.cfg.planet_radius_km
	return _km_text(angle_rad * r)

static func _km_text(km: float) -> String:
	return "%d km" % int(round(km)) if km < 10000.0 else "%.1fk km" % (km / 1000.0)

## Detail lines for the placement preview: outcome, system, neighbours, bonuses.
## Each entry is [text, Color].
func _placement_detail_lines(def: DistrictDef, chk: Dictionary, sys: Dictionary) -> Array:
	var good := Color(0.45, 1.0, 0.55)
	var bad  := Color(1.0, 0.45, 0.40)
	var info := Color(0.65, 0.82, 1.0)
	var lines: Array = []
	if not chk["ok"]:
		lines.append([chk["reason"], bad])
	elif not sys["ok"]:
		lines.append([sys["reason"], bad])
	else:
		lines.append(["Click to place", good])
	if def.is_system_anchor():
		lines.append(["Founds a new city", info])
	elif sys["anchor"] != "":
		lines.append(["District of %s" % sys["anchor"], info])
	return lines

## Feature lines for a site ({ feature_id: share }): one per feature, with its
## step and what it boosts, e.g. ["Mountain x2: Production, Science", colour].
func _feature_lines(site: Dictionary) -> Array:
	var out: Array = []
	for fid: String in FeatureMap.CATALOGUE:
		if not site.has(fid) or FeatureMap.helped_families(fid) == "":
			continue
		var share := float(site[fid])
		out.append(["%s %s: %s" % [FeatureMap.feature_label(fid), _feature_step_text(share),
			FeatureMap.helped_families(fid)],
			Color(0.95, 0.85, 0.55) if share >= 1.0 else Color(0.80, 0.74, 0.55)])
	return out

## "x2" on a feature, "x1.5" near it.
static func _feature_step_text(share: float) -> String:
	return Economy.mult_text(1.0 + FeatureMap.step_bonus(share))

## Location bonus as text lines (Location.breakdown), in x (playtest 12.11);
## `detailed` also names the contributing neighbouring districts.
func _location_lines(loc: Dictionary, detailed: bool = false) -> Array[String]:
	var out: Array[String] = []
	out.append("Location  %s" % Economy.mult_text(float(loc["mult"])))
	var near: POIData = loc.get("nearest", null)
	if near != null:
		out.append("  %s  %s distance: %s to %s" % [Economy.mult_text(1.0 + float(loc["distance"])),
			Location.band_label(loc["band"]), _km_text(float(loc["nearest_km"])), near.shown_name()])
	if float(loc["proximity"]) > 0.0:
		out.append("  %s  nearby districts" % Economy.mult_delta_text(float(loc["proximity"])))
	if float(loc["centre"]) > 0.0:
		out.append("  %s  Capital proximity" % Economy.mult_delta_text(float(loc["centre"])))
	if detailed:
		for src: Dictionary in loc["sources"]:
			out.append("      %s  %s  // %s%s" % [Economy.mult_delta_text(float(src["share"])), (src["poi"] as POIData).shown_name(),
				_km_text(float(src["km"])), "  (linked)" if src["kind"] == "cross" else ""])
	return out

const GEO_KEY_COL := Color(0.75, 0.82, 0.95)

## Geography rows show the land's own bonus and any research increment separately.
func _geo_rows(site: Dictionary, outputs: Dictionary, in_orbit: bool, research_only: bool = false) -> Array:
	var head := UIIcons.bb("map", 11, GEO_KEY_COL) + " Geography"
	if in_orbit:
		return [] if research_only else [[head, _bb("none in orbit", BB_DIM)]]
	var good := UIStyle.color(&"good")
	var fams: Array[String] = []
	var icon_of := {}
	for id: String in outputs:
		var fam := FeatureMap.family_of(id)
		if not fams.has(fam):
			fams.append(fam)
			icon_of[fam] = id
	var rows: Array = []
	for fam in fams:
		var id: String = icon_of[fam]
		var col := Economy.color_of(id) if id != Economy.RAW else Color(0.85, 0.78, 0.70)
		var output_icon := UIIcons.bb(id, 11, col) + " " if fams.size() > 1 else ""
		for fid: String in FeatureMap.CATALOGUE:
			var share := float(site.get(fid, 0.0))
			var base := FeatureMap.feature_base_bonus(fid, fam, share)
			if base <= 0.0:
				continue
			var feature_name := FeatureMap.feature_name(fid)
			var color := FeatureMap.feature_color(fid)
			if not research_only:
				rows.append([output_icon + _bb("[b]%s[/b]" % feature_name, color)
					+ (_bb(" nearby", BB_DIM) if share < 1.0 else ""), _bb(Economy.mult_text(1.0 + base), good)])
			var extra := base * (SkillTree.get_feature_mult(fid) - 1.0)
			if extra > 0.0005:
				rows.append([output_icon + _bb("%s Specialisation" % feature_name, color),
					_bb(Economy.mult_delta_text(extra), good)])
	if rows.is_empty() and not research_only:
		rows.append([head, _bb("none here", BB_DIM)])
	return rows

## The placement card's last word before the cost (revision 12.11): per kind of
## output, "[icon] Total" and what this spot multiplies it by — geography ×
## location, as the district's income takes them (Economy.site_mult). Bold, at
## the rows' size.
func _site_total_rows(probe: POIData, outputs: Dictionary) -> Array:
	var rows: Array = []
	var seen := {}
	var loc := Location.mult(current_data, probe)
	var good := UIStyle.color(&"good")
	for id: String in outputs:
		var fam := FeatureMap.family_of(id)
		if seen.has(fam):
			continue
		seen[fam] = true
		var col := Economy.color_of(id) if id != Economy.RAW else Color(0.85, 0.78, 0.70)
		var m := Economy.site_mult(FeatureMap.terrain_mult(current_data, probe, id), loc)
		rows.append([UIIcons.bb(id, 11, col) + " " + _bb("[b]Total[/b]", Color(0.90, 0.94, 1.0)),
			_bb("[b]%s[/b]" % Economy.mult_text(m), good if m > 1.0 + 0.005 else Color.html(BB_DIM))])
	return rows

## The placement card's title size (the district's name).
const PLACE_TITLE_FONT := 15

## "helps N of 5" coloured along a scale: 0 dim, then red → green as N climbs
## to 5 (revision 12.11: the three-step colour didn't say much).
static func _scale_color(n: int, of: int) -> Color:
	if n <= 0:
		return Color.html(BB_DIM)
	var t := clampf(float(n - 1) / float(maxi(of - 1, 1)), 0.0, 1.0)
	var bad := Color(0.95, 0.42, 0.38)
	var mid := Color(0.96, 0.80, 0.40)
	var good := UIStyle.color(&"good")
	return bad.lerp(mid, t * 2.0) if t < 0.5 else mid.lerp(good, (t - 0.5) * 2.0)

## "[icon] Credits" in the resource's colour.
func _res_name_bb(id: String) -> String:
	var col := Economy.color_of(id) if id != Economy.RAW else Color(0.85, 0.78, 0.70)
	var nm := "Raw" if id == Economy.RAW else (PlanetTags.resource_label(id).capitalize() if id == Economy.POPULATION else Economy.display_name(id))
	return UIIcons.bb(id, 11, col) + " " + _bb(nm, col)

## Location rows, including the nearest district even at the 1x tier.
func _location_rows(loc: Dictionary) -> Array:
	var rows: Array = []
	var near: POIData = loc.get("nearest", null)
	if near == null:
		return rows
	var total := float(loc["mult"])
	var good := UIStyle.color(&"good")
	var key := Color(0.78, 0.82, 0.92)
	var dv := float(loc["distance"])
	var where := "%s to %s" % [_km_text(float(loc["nearest_km"])), near.shown_name()]
	rows.append([_bb("%s distance" % Location.band_label(loc["band"]), key) + _bb("  %s" % where, BB_DIM),
		_bb(Economy.mult_text(1.0 + dv), good if dv > 0.0 else Color.html(BB_DIM))])
	var pv := float(loc["proximity"])
	if pv > 0.0:
		var n: int = (loc.get("sources", []) as Array).size()
		rows.append([_bb("Nearby districts", key) + _bb("  %d" % n, BB_DIM), _bb(Economy.mult_delta_text(pv), good)])
	var centre := float(loc["centre"])
	if centre > 0.0:
		rows.append([_bb("Capital proximity", key), _bb(Economy.mult_delta_text(centre), good)])
	rows.append([UIIcons.bb("explore", 11, GEO_KEY_COL) + " " + _bb("Location total", Color(0.90, 0.94, 1.0)),
		_bb("[b]%s[/b]" % Economy.mult_text(total), good if total > 1.005 else Color.html(BB_DIM))])
	return rows

static func _distance_tier_text(loc: Dictionary) -> String:
	return "%s %s" % [Location.band_label(loc["band"]), Economy.mult_text(1.0 + float(loc["distance"]))]

## Distance and proximity bonuses can change independently for existing districts.
func _neighbour_effect_rows(probe: POIData) -> Array:
	var rows: Array = []
	var key := Color(0.78, 0.82, 0.92)
	var good := UIStyle.color(&"good")
	var bad := Color.html(BB_BAD)
	for p: POIData in current_data.custom_pois:
		if p.constructing or p.is_orbital() or p.is_city():
			continue
		var before := Location.breakdown(current_data, p)
		var after := Location.breakdown_with(current_data, p, probe)
		if before["band"] != after["band"]:
			rows.append([_bb("%s  /  Distance" % p.shown_name(), key),
				_bb("%s → %s" % [_distance_tier_text(before), _distance_tier_text(after)],
					good if float(after["distance"]) > float(before["distance"]) else bad)])
		var proximity_change := float(after["proximity"]) - float(before["proximity"])
		if absf(proximity_change) >= 0.005:
			rows.append([_bb("%s  /  Neighbours" % p.shown_name(), key),
				_bb(Economy.mult_delta_text(proximity_change), good if proximity_change > 0.0 else bad)])
		var capital_change := float(after["centre"]) - float(before["centre"])
		if absf(capital_change) >= 0.005:
			rows.append([_bb("%s  /  Capital proximity" % p.shown_name(), key),
				_bb(Economy.mult_delta_text(capital_change), good if capital_change > 0.0 else bad)])
	if not rows.is_empty():
		rows.push_front([UIIcons.bb("district", 11, GEO_KEY_COL) + " " + _bb("Effect on neighbours", Color(0.90, 0.94, 1.0)), ""])
	return rows

## Rows as tooltip lines: "left   right".
static func _rows_text(rows: Array) -> Array[String]:
	var out: Array[String] = []
	for r: Array in rows:
		if r.is_empty():   # a separator row (placement card): nothing in text
			continue
		out.append(String(r[0]) + ("    " + String(r[1]) if r.size() > 1 and String(r[1]) != "" else ""))
	return out

func _family_bonus_lines(site: Dictionary, outputs: Dictionary, in_orbit: bool) -> Array[String]:
	return _rows_text(_geo_rows(site, outputs, in_orbit))

func _location_simple_lines(loc: Dictionary) -> Array[String]:
	return _rows_text(_location_rows(loc))

static func _pct(v: float) -> String:
	var p := v * 100.0
	return "%d" % int(round(p)) if is_equal_approx(p, round(p)) else "%.1f" % p

## The site as the district would stand there: its features, the parent
## City's carried over (bonuses and site buildings read it).
func _site_probe(def: DistrictDef, tags: Dictionary, coastal: bool, terrain: int, lon: float, lat: float) -> POIData:
	var probe := POIData.new()
	probe.label = ""   # not a district: nothing caches it (POIData's default is "Site")
	probe.coastal = coastal
	probe.resource_tags = tags
	probe.terrain = terrain
	probe.type_tag = def.type_key()
	probe.poi_type = def.to_poi_type()
	probe.lon_deg = rad_to_deg(lon)
	probe.lat_deg = rad_to_deg(lat)
	probe.site_features = FeatureMap.shares(current_data, lon, lat)
	if not def.is_system_anchor() and _placing_parent != null:   # the City's features carry over
		probe.parent_city = _placing_parent.label
	return probe

## Site buildings this spot opens, with what opens them ("River Extractor —
## River"): the ones it can't build are left out (playtest 31.10).
func _site_building_rows(def: DistrictDef, probe: POIData) -> Array:
	var rows: Array = []
	var buildings := BuildingDef.for_poi_and_planet(def.to_poi_type(), current_data.planet_type, def.is_orbital, false, current_data.seed)
	for b: BuildingDef in buildings:
		if b.required_tag == "" and not b.requires_coastal and b.required_terrain.is_empty() \
				and b.required_features.is_empty():
			continue
		if b.site_block_reason(probe, current_data) != "":
			continue
		var why: Array[String] = []
		for fid: String in b.required_features:
			if float(probe.site_features.get(fid, 0.0)) > 0.0:
				why.append(_bb(FeatureMap.feature_name(fid), FeatureMap.feature_color(fid)))
		if b.requires_coastal:
			why.append(_bb("Coast", FeatureMap.feature_color("terrain_seacoast")))
		if not b.required_terrain.is_empty() and probe.terrain in b.required_terrain:
			why.append(_bb(BuildingDef.terrain_label(probe.terrain), Color(0.78, 0.82, 0.92)))
		if b.required_tag != "":
			why.append(_bb(BuildingDef.tag_label(b.required_tag), Color(0.78, 0.82, 0.92)))
		rows.append([UIIcons.bb(_building_icon(b), 11, b.output_color()) + " " + _bb(b.display_name, Color(0.90, 0.94, 1.0)),
			_bb("due to ", BB_DIM) + ", ".join(why)])
	return rows

## The placement card (playtest 31.10): the district type and whether this
## spot takes it, the spot's name under it; the bonuses it would get; the site
## buildings it opens; at the bottom what it would make (cycle beside) with the
## cost in the bottom-right corner — sections of [left, right] BBCode rows that
## POILayer draws with a separator between sections.
var _last_probe: POIData = null

func _placement_card(def: DistrictDef, chk: Dictionary, sys: Dictionary, site_name: String,
		lon: float, lat: float, terrain: Dictionary) -> Array:
	var ok: bool = chk["ok"] and sys["ok"]
	var good := UIStyle.color(&"good")
	var head: Array = []
	head.append(["[font_size=%d]%s[/font_size]" % [PLACE_TITLE_FONT, def.display_name],
		_bb(Narrative.ui("course.click_place"), good) if ok else _bb(Narrative.ui("course.cant_place"), BB_BAD)])
	head.append([_bb(site_name, Color(0.78, 0.82, 0.92)), ""])
	if not ok:
		head.append([_bb(String(chk["reason"]) if not chk["ok"] else String(sys["reason"]), BB_BAD), ""])
	var card: Array = [head]
	var probe := _site_probe(def, ResourceMap.sample(current_data.seed, lon, lat), terrain["coastal"],
		int(terrain["terrain"]), lon, lat)
	_last_probe = probe   # the console's `loc`
	# a City: no per-output bonus rows; "Within reach" below says more (10.11)
	if not def.is_system_anchor():
		if not def.base_outputs.is_empty():
			card.append(_geo_rows(probe.site_features, def.base_outputs, false))
		var loc_rows := _location_rows(Location.breakdown(current_data, probe))
		if not loc_rows.is_empty():
			card.append(loc_rows)
	if def.is_system_anchor():   # a City: what its reach holds for later districts
		# playtest 16.11: only "Within reach" + the yields; the land-under and
		# feature-share rows were too much for a first placement
		card.append(_reach_rows(lon, lat))
	var nb_rows := _neighbour_effect_rows(probe)
	if not nb_rows.is_empty():
		card.append(nb_rows)
	var site_rows := _site_building_rows(def, probe)
	if not site_rows.is_empty():
		card.append(site_rows)
	# bottom: what it makes here (cycle beside) │ the cost, bottom-right
	var pp := GameState.get_planet(current_data.seed)
	var made: Array[String] = []
	var stock := false
	if not def.base_outputs.is_empty():
		var inc := ProductionManager.district_income_raw(current_data, probe)
		for id: String in inc:
			made.append(_res_bb(id, float(inc[id])))
			stock = stock or (id != Economy.ENERGY and id != Economy.POPULATION)
	var left := (_cycle_bb(ProductionManager.district_cycle_sec(def)) + "   " if stock else "") + "   ".join(made)
	var right: String
	var can_pay := true
	if _moving_poi != null:
		var fee := Settlement.move_fee(current_data, _moving_poi)
		right = _bb("Fee  ", BB_DIM) + _cost_bb(fee, 0, current_data, pp)
		can_pay = GameState.credits >= fee
	else:
		var pl := _parent_label()
		var full := DistrictDef.placement_full_cost(def, current_data, pl)
		right = _full_cost_bb(full, Economy.founding_pop(def, current_data, pl), current_data, pp)
		can_pay = Economy.can_pay(full)
	if not def.base_outputs.is_empty() and not def.is_system_anchor():
		card.append(_site_total_rows(probe, def.base_outputs))
	card.append([[left, right, can_pay]])
	return card

## What lies within a City's reach if it stood at (lon, lat): the share of its
## land under each feature that helps a district family (sampled on rings out to
## the reach of a Lv 1 City), and how many of the five families get help there.
## Playtest 07.11: placing the first City offered nothing to decide by.
const REACH_RINGS := [[0.0, 1], [0.3, 8], [0.55, 12], [0.8, 16], [1.0, 20]]
const REACH_FAMILIES := ["production", "science", "residential", "commercial", "energy"]
var _reach_cache := {}   # "seed:lon,lat" -> summary

func _reach_summary(lon: float, lat: float, cache := true) -> Dictionary:
	var key := "%d:%d,%d" % [current_data.seed, roundi(rad_to_deg(lon) * 2.0), roundi(rad_to_deg(lat) * 2.0)]
	if cache and _reach_cache.has(key):
		return _reach_cache[key]
	var r := deg_to_rad(TerrainSampler.city_reach_deg(current_data, 1))
	var counts := {}
	var land := 0
	var total := 0
	var water := 0
	# a point with no feature is open ground, not water, on a world without seas
	# (playtest 12.11: the Moon read "Mostly water"); seas are checked for real,
	# only on the shown path (cache) since the suggestion scan calls this a lot
	var seas := PlanetData.get_shader_type(current_data.planet_type) not in \
		[PlanetData.ShaderType.MOON, PlanetData.ShaderType.ASTEROID, PlanetData.ShaderType.GAS]
	for ring: Array in REACH_RINGS:
		var d := r * float(ring[0])
		var n := int(ring[1])
		for k in n:
			var a := TAU * float(k) / float(n)
			var plat := clampf(lat + sin(a) * d, -PI * 0.5, PI * 0.5)
			var plon := lon + cos(a) * d / maxf(cos(lat), 0.2)
			var m := FeatureMap.mask_at(current_data.seed, plon, plat)
			total += 1
			if m == 0:
				if cache and seas and TerrainSampler.is_water(TerrainSampler.sample(current_data, plon, plat)["terrain"]):
					water += 1
				continue
			land += 1
			for f in FeatureMap.IDS.size():
				if f != FeatureMap.F.WIND and m & (1 << f):
					var fid: String = FeatureMap.IDS[f]
					counts[fid] = int(counts.get(fid, 0)) + 1
	var fams := {}
	var table: Dictionary = Balance.cfg.terrain_bonuses
	for fid: String in counts:
		if int(counts[fid]) >= 2:
			for fam: String in table.get(fid, {}):
				fams[fam] = true
	var out := {"counts": counts, "land": land, "total": total, "water": water, "families": fams.keys()}
	if cache:
		if _reach_cache.size() > 512:
			_reach_cache.clear()
		_reach_cache[key] = out
	return out

# ── Tutorial district spots (playtest 12.11) ────────────────────────────────
## The guided tutorial suggests the highest-scoring sampled spot for the district being placed.
const GUIDE_KINDS := [DistrictDef.Type.GENERATOR, DistrictDef.Type.MINING, DistrictDef.Type.SCIENCE,
	DistrictDef.Type.COMMERCIAL, DistrictDef.Type.RESIDENTIAL]

func _suggest_guide_site(def: DistrictDef, parent: POIData) -> void:
	if ColonyTutorial.active() and not ColonyTutorial.placement_assisted():
		return
	if parent == null or current_data == null or def.is_system_anchor() or def.is_orbital \
			or not Guide.is_active() or Guide.checklist_mode() or not GUIDE_KINDS.has(def.id):
		return
	if def.base_outputs.is_empty() or Guide._has_district(current_data, def.id):
		return
	var planned_energy := Vector2.INF
	if ColonyTutorial.active():
		var plan: Dictionary = GameState.story_flags.get(TutorialSites.PLAN, {})
		var site: Vector2 = plan.get(ColonyTutorial.step(), Vector2.INF)
		if site != Vector2.INF and TerrainSampler.check_site(current_data, def, site.x, site.y)["ok"] \
				and _placement_system_check(def, site.x, site.y)["ok"]:
			poi_layer.suggested_sites = [TutorialSites.marker(site, current_data)]
			return
		if def.id == DistrictDef.Type.GENERATOR:
			var wind_site := _find_tutorial_wind_site(def, parent)
			if wind_site != Vector2.INF:
				poi_layer.suggested_sites = [TutorialSites.marker(wind_site, current_data)]
				return
		if def.id == DistrictDef.Type.RESIDENTIAL:
			planned_energy = plan.get("energy", Vector2.INF)

	var existing_multipliers := {}
	for poi: POIData in current_data.custom_pois:
		if not poi.is_city() and not poi.is_orbital():
			existing_multipliers[poi] = Location.mult(current_data, poi)

	# Guided district types each have one base output, as shown by the card's Total row.
	var output_id := String(def.base_outputs.keys()[0])
	var min_angle := deg_to_rad(TerrainSampler.min_spacing_deg(current_data))
	var best_score := -INF
	var best_site := {}
	const DIRECTIONS := 24
	for ring: Dictionary in poi_layer.placement_rings:
		var lon := float(ring["lon"])
		var lat := float(ring["lat"])
		var centre := _lonlat_to_world(lon, lat)
		var east := Vector3(cos(lon), 0.0, -sin(lon))
		var north := east.cross(centre)
		var max_angle := minf(float(ring["r"]), PI)
		for fraction: float in [0.05, 0.2, 0.4, 0.6, 0.8, 0.95]:
			var angle := lerpf(min_angle, max_angle, fraction)
			var ring_centre := centre * cos(angle)
			var ring_radius := sin(angle)
			for k in DIRECTIONS:
				var bearing := TAU * float(k) / float(DIRECTIONS) + fraction * 0.7
				var tangent := east * cos(bearing) + north * sin(bearing)
				var point := ring_centre + tangent * ring_radius
				var site_lon := atan2(point.x, point.z)
				var site_lat := asin(clampf(-point.y, -1.0, 1.0))
				if planned_energy != Vector2.INF and TerrainSampler.angular_distance(
						site_lon, site_lat, planned_energy.x, planned_energy.y) < min_angle:
					continue
				var check := TerrainSampler.check_site(current_data, def, site_lon, site_lat)
				if not check["ok"] or not _placement_system_check(def, site_lon, site_lat)["ok"]:
					continue
				var terrain: Dictionary = check["terrain"]
				var probe := _site_probe(def, {}, bool(terrain["coastal"]), int(terrain["terrain"]), site_lon, site_lat)
				var score := _guide_site_score(probe, output_id, existing_multipliers)
				if ColonyTutorial.active():
					var total := Economy.site_mult(FeatureMap.terrain_mult(current_data, probe, output_id),
						Location.mult(current_data, probe))
					score = -absf(total - 2.0)
				if score > best_score:
					best_score = score
					best_site = {"lon": site_lon, "lat": site_lat, "r": min_angle * 0.47}
	if not best_site.is_empty():
		poi_layer.suggested_sites = [best_site]

func _find_tutorial_wind_site(def: DistrictDef, parent: POIData) -> Vector2:
	var turbine := BuildingDef.find("wind_turbine")
	var best := Vector2.INF
	var error := INF
	var reach := _city_reach_rad(parent.label) + deg_to_rad(TerrainSampler.territory_radius_deg(current_data, parent))
	var centre := Vector2(deg_to_rad(parent.lon_deg), deg_to_rad(parent.lat_deg))
	for site: Vector2 in TutorialSites.wind_cells(current_data):
		if TerrainSampler.angular_distance(centre.x, centre.y, site.x, site.y) > reach:
			continue
		var check := TerrainSampler.check_site(current_data, def, site.x, site.y)
		if not check["ok"] or not _placement_system_check(def, site.x, site.y)["ok"]:
			continue
		var terrain: Dictionary = check["terrain"]
		var probe := _site_probe(def, {}, bool(terrain["coastal"]), int(terrain["terrain"]), site.x, site.y)
		if not turbine.site_block_reason(probe, current_data).is_empty():
			continue
		var location := Location.mult(current_data, probe)
		var total := Economy.site_mult(FeatureMap.terrain_mult(current_data, probe, Economy.ENERGY), location)
		var difference := absf(total - 2.0) + absf(location - 2.0)
		if difference < error:
			error = difference
			best = site
			if is_zero_approx(error):
				break
	return best

func _guide_site_score(probe: POIData, output_id: String, existing_multipliers: Dictionary) -> float:
	var geography := FeatureMap.terrain_mult(current_data, probe, output_id)
	var score := Economy.site_mult(geography, Location.mult(current_data, probe))
	for poi: POIData in existing_multipliers:
		var after := float(Location.breakdown_with(current_data, poi, probe)["mult"])
		score += after - float(existing_multipliers[poi])
	return score

## Up to SUGGEST_COUNT good spots for the first City, far enough apart: scored
## by how many district kinds the land in reach helps, then how much of it is
## land and how varied it is. Each must take a City ({lon, lat, r}, radians).
const SUGGEST_COUNT := 3
func _suggest_city_sites(def: DistrictDef) -> Array:
	var out: Array = []
	if current_data == null:
		return out
	if ColonyTutorial.active():
		var saved: Dictionary = GameState.story_flags.get(TutorialSites.PLAN, {})
		if saved.has("city"):
			return [TutorialSites.marker(saved["city"], current_data)]
	var cands: Array = []
	var lat_lim := int(TerrainSampler.MAX_PLACE_LAT_DEG) - 5
	for lat_d in range(-lat_lim, lat_lim + 1, 5):
		var lat := deg_to_rad(float(lat_d))
		var lon_step := 5.0 / maxf(cos(lat), 0.3)
		var lon_d := 0.0
		while lon_d < 360.0:
			var lon := deg_to_rad(lon_d)
			lon_d += lon_step
			if FeatureMap.mask_at(current_data.seed, lon, lat) == 0:
				continue
			var sm := _reach_summary(lon, lat, false)
			var score := float((sm["families"] as Array).size()) * 10.0 \
				+ 5.0 * float(sm["land"]) / maxf(float(sm["total"]), 1.0) + 0.5 * float((sm["counts"] as Dictionary).size())
			cands.append([score, lon, lat])
	cands.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) > float(y[0]))
	var r := deg_to_rad(TerrainSampler.city_reach_deg(current_data, 1))
	for c: Array in cands:
		if out.size() >= SUGGEST_COUNT:
			break
		var apart := true
		for o: Dictionary in out:
			if TerrainSampler.angular_distance(float(c[1]), float(c[2]), float(o["lon"]), float(o["lat"])) < r * 1.5:
				apart = false
				break
		if apart and bool(TerrainSampler.check_site(current_data, def, float(c[1]), float(c[2]))["ok"]):
			out.append({"lon": float(c[1]), "lat": float(c[2]), "r": r})
	if ColonyTutorial.active() and not out.is_empty():
		return [TutorialSites.marker(Vector2(out[0]["lon"], out[0]["lat"]), current_data)]
	return out

## The reach summary as one card row: how many district kinds the land helps
## (plus a warning when the reach is mostly water).
func _reach_rows(lon: float, lat: float) -> Array:
	var sm := _reach_summary(lon, lat)
	var rows: Array = []
	var nf: int = (sm["families"] as Array).size()
	var col := _scale_color(nf, REACH_FAMILIES.size())
	# playtest 16.11: the feature-share list is gone; the count says enough
	if int(sm.get("water", 0)) * 2 > int(sm["total"]):
		rows.append([_bb("Mostly water: little room for districts", BB_BAD), ""])
		rows.append([])
	rows.append([UIIcons.bb("explore", 11, GEO_KEY_COL) + " " + _bb("Within reach", Color(0.90, 0.94, 1.0)),
		_bb("[b]helps %d of %d district kinds[/b]" % [nf, REACH_FAMILIES.size()], col)])
	return rows

func _snap_to_tutorial_site(hit: Dictionary) -> bool:
	var target: Dictionary
	if TutorialSites.uses_fixed_course(current_data):
		var site := TutorialSites.course_site(_placing_def)
		if site == Vector2.INF:
			return false
		target = TutorialSites.marker(site, current_data)
	elif not ColonyTutorial.placement_assisted() or poi_layer.suggested_sites.is_empty():
		return true
	else:
		target = poi_layer.suggested_sites[0]
	if TerrainSampler.angular_distance(hit["lon"], hit["lat"], target["lon"], target["lat"]) > float(target["r"]):
		return false
	hit["lon"] = target["lon"]
	hit["lat"] = target["lat"]
	return true

func _check_district_site(def: DistrictDef, lon: float, lat: float) -> Dictionary:
	if TutorialSites.uses_fixed_course(current_data) and TutorialSites.course_site(def) == Vector2(lon, lat):
		return {"ok": true, "reason": "", "terrain": TerrainSampler.sample(current_data, lon, lat)}
	return TerrainSampler.check_site(current_data, def, lon, lat)

func _try_place_district(global_pos: Vector2) -> void:
	if _placing_wonder != null:
		_try_place_wonder(global_pos)
		return
	var hit := _screen_to_lonlat(global_pos)
	if not hit["hit"] or current_data == null:
		return
	var def := _placing_def
	if _moving_poi != null:
		if ColonyTutorial.active():
			return
		_try_move_here(Vector2(hit["lon"], hit["lat"]))
		return
	if def == null or not ColonyTutorial.permits_district(def.id):
		return
	if not _snap_to_tutorial_site(hit):
		AudioManager.play("denied")
		return
	var chk := _check_district_site(def, hit["lon"], hit["lat"])
	if not chk["ok"] or not _placement_system_check(def, hit["lon"], hit["lat"])["ok"]:
		AudioManager.play("error")
		return
	var parent_label := _parent_label()
	var cost := DistrictDef.placement_cost(def, current_data, parent_label)
	var full := DistrictDef.placement_full_cost(def, current_data, parent_label)
	if not Economy.can_pay(full):
		AudioManager.play("error")
		_show_unlock_toast("Can't build here yet", Economy.cost_block(full))
		return
	var site := Vector2(hit["lon"], hit["lat"])
	if def.is_system_anchor():
		# Founding a City: name it first (the site stays highlighted meanwhile)
		_prompt_city_name(def, site, cost)
		return
	Economy.pay(full)
	_end_district_placement(true)
	_spawn_district(current_data, def.suggest_name(current_data, parent_label), def, site, parent_label)

## Modal "Name your city" box; founding happens on confirm.
func _prompt_city_name(def: DistrictDef, site: Vector2, cost: float) -> void:
	if _naming_open:
		return
	_naming_open = true
	var title := "Name your Capital" if _mandatory_city else ("Name your first %s City" % current_data.planet_name if _lunar_landing else "Name your City")
	var p := ModalPopup.open(self, title, "city", "", 210)
	# Esc / ✕ goes back to picking the spot (the placing goes on, the first City
	# still has to be founded), 10.11: Esc did nothing on the first Capital
	p.dismissable = true
	var edit := LineEdit.new()
	edit.text = def.suggest_name(current_data)
	edit.max_length = 28
	edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_content(edit)
	var ok_btn := p.confirm_button()
	ok_btn.label_text = "LAND HERE" if _lunar_landing else Narrative.ui("course.found_city")
	ok_btn.icon_name = "rocket" if _lunar_landing else "city"
	if cost > 0.0:
		ok_btn.counter_items = _cost_items({Economy.CREDITS: cost})
	p.closed.connect(func() -> void: _naming_open = false)
	var confirm := func() -> void:
		var nm := edit.text.strip_edges()
		if nm.is_empty():
			nm = def.suggest_name(current_data)
		if current_data == null or not GameState.spend_credits(cost):
			AudioManager.play("error")
			p.close()
			return
		p.close()
		_mandatory_city = false
		var landing := _lunar_landing
		_end_district_placement()
		if landing:
			_land_lander(nm, def, site)
			return
		AudioManager.play("construct")
		_spawn_district(current_data, nm, def, site, "")
	ok_btn.pressed.connect(confirm)
	# Enter founds it, but not while a story line is up: Enter/Space there move
	# the dialogue on, and the box (still focused) took them as FOUND CITY.
	edit.text_submitted.connect(func(_t: String) -> void:
		if Narrative.is_busy():
			return
		confirm.call())
	await get_tree().process_frame
	if is_instance_valid(edit):
		edit.grab_focus()
		edit.select_all()

func _on_planet_clicked(_screen_pos: Vector2) -> void:
	if _naming_open or GameState.showcase_mode:
		return
	if _is_placing_site():
		_try_place_district(_screen_pos)
		return
	if ColonyTutorial.is_simulation():
		return
	var owned := _territory_at_screen(_screen_pos)
	if owned >= 0:
		AudioManager.play("poi_select")
		poi_layer.select_poi(owned)
		_on_district_clicked(owned, {})
		return
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.deselect()
	# Trade over the panel steps aside first, so the planet panel shows instead
	# of rebuilding under it (playtest 12.11), as picking a district does
	var sp := get_node_or_null("SidePanel") as LeftPanel
	if sp != null and sp.overlay() is TradePanel:
		_reveal_panel()
	if current_data != null:
		_go_up_one_level()

	var hit := _screen_to_lonlat(_screen_pos)
	if hit["hit"]:
		var lat_d := rad_to_deg(float(hit["lat"]))
		var lon_d := rad_to_deg(float(hit["lon"]))

		if DevConsole.show_planet_coords:
			var text := "%.1f : %.1f" % [lon_d, lat_d]
			poi_layer.spawn_floating_text(lon_d, lat_d, text, Color(0.4, 1.0, 0.4), 7)

		# Terrain sound + particle burst based on planet type
		if current_data != null:
			_spawn_terrain_hit(_screen_pos, current_data.planet_type)

	poi_layer.deselect_all()
	_build_planet_overview(current_data)

func _show_colonize_popup(data: PlanetData, _pp: PlanetProgress) -> void:
	var moon := data.planet_type == PlanetData.Type.MOON
	var p := ModalPopup.open(self, "Establish Outpost" if moon else "Colonize Planet", "planet")
	var cost := 1000.0
	p.add_row("Cost", HUDManager.fmt_credits(cost) + " credits",
		InfoRow.Tone.GOOD if GameState.credits >= cost else InfoRow.Tone.BAD)
	p.add_row("Time", "30 s")
	var ok := p.confirm_button()
	ok.label_text = "CONFIRM"
	ok.disabled = GameState.credits < cost
	ok.pressed.connect(func() -> void:
		p.close()
		if GameState.colonize_planet(data.seed):
			_build_planet_overview(data))

## Keeps a cost-gated button's enabled state current: re-checks `can_use`
## a few times a second, so it lights up as soon as the resources are there
## (no reopening the panel).
func _live_enable(btn: BaseButton, can_use: Callable) -> void:
	btn.disabled = not bool(can_use.call())
	var t := Timer.new()
	t.wait_time = 0.25
	t.autostart = true
	t.timeout.connect(func() -> void:
		var ok := bool(can_use.call())
		if btn.disabled == ok:
			btn.disabled = not ok)
	btn.add_child(t)

## How much of a level-up cost key the player has: credits, a resource id, or
## "ANY_T<n>" (all raw minerals of that tier together).
func _level_cost_have(k: String) -> float:
	if k == "credits":
		return GameState.credits
	if k.begins_with("ANY_T"):
		var tier := k.trim_prefix("ANY_T").to_int()
		var total := 0.0
		for rid: String in GameState.global_resources:
			var rd: ResourceData = GameState.known_resources.get(rid) as ResourceData
			if rd != null and rd.tag == ResourceData.Tag.RAW_MINERAL and rd.tier == tier:
				total += GameState.global_resources[rid]
		return total
	return GameState.global_resources.get(k, 0.0)

## What levelling the planet gives and needs (the button's tooltip).
## The planet level-up tip, the level-up standard (playtest 31.10): Lv now →
## next, what changes as icon rows (before → after, gain), what it needs in
## red while short; the cost in the bottom-right corner.
func _show_planet_level_tip(data: PlanetData, pp: PlanetProgress) -> void:
	var next := pp.level + 1
	var have := Leveling.planet_city_levels(data, pp)
	var need := Leveling.planet_level_req(next)
	var cities_now := Leveling.max_cities(pp)
	var lines: Array[String] = [_bb("Lv %d  →  [b]Lv %d[/b]" % [pp.level, next], "#e8ecf6"), "",
		_change_row("city", float(cities_now), float(cities_now + 1)), "",
		_bb("Requires %d City levels (has %d)" % [need, have], BB_BAD if have < need else BB_DIM),
		_bb("Levelling up each City (the Orbit too) adds to it.", BB_DIM)]
	var cost := pp.get_upgrade_cost()
	var block := Leveling.planet_level_block(data, pp)
	if block != "" and have >= need:   # the City levels are already said above
		lines.append("")
		lines.append(_bb("➡ " + block, BB_BAD))
	var parts: Array[String] = []
	for k in cost.keys():
		var ks := str(k)
		if ks == "credits":
			parts.append(_cost_bb(float(cost[k]), 0, data, pp))
		else:
			# raw minerals of any kind by the raw icon (playtest 31.10), others by theirs
			var short := _level_cost_have(ks) < float(cost[k])
			var rid := Economy.RAW if ks.begins_with("ANY_T") else ks
			var col: Color = Color.html(BB_BAD) if short else (Color(0.85, 0.78, 0.70) if rid == Economy.RAW else Economy.color_of(rid))
			parts.append((UIIcons.bb(rid, 11, col) + " " + _bb(Economy.fmt(float(cost[k])), col)) if UIIcons.has_icon(rid) \
				else _bb("%s %s" % [Economy.fmt(float(cost[k])), Economy.display_name(rid)], col))
	var can_pay := true
	for k in cost.keys():
		can_pay = can_pay and (GameState.credits if str(k) == "credits" else _level_cost_have(str(k))) >= float(cost[k])
	TooltipManager.show_tip("Planet level up", "\n".join(lines))
	TooltipManager.set_footer("", "   ".join(parts), can_pay)

func _show_level_up_popup(pp: PlanetProgress) -> void:
	if pp.is_upgrading:
		return
	var pd_lv: PlanetData = GameState.get_planet_data(pp.planet_seed)
	var p := ModalPopup.open(self, "Upgrade Planet", "upgrade",
		"Raise %s to Lv %d." % [pd_lv.planet_name if pd_lv != null else "the planet", pp.level + 1])
	var cost := pp.get_upgrade_cost()
	# what the level opens
	p.add_item("CITIES", "city", "+1", "Room for one more City  (%d → %d)" % [Leveling.max_cities(pp), Leveling.max_cities(pp) + 1])
	# cost, each line red while short
	for k in cost.keys():
		var k_str: String = str(k)
		var need: float = float(cost[k])
		var have := _level_cost_have(k_str)
		var label := "Credits"
		if k_str.begins_with("ANY_T"):
			var tier := k_str.trim_prefix("ANY_T").to_int()
			label = "Raw minerals (any)" if tier == 1 else "Raw minerals T%d (any)" % tier
		elif k_str != "credits":
			var rd := GameState.known_resources.get(k_str) as ResourceData
			label = rd.unique_name if rd != null else k_str.capitalize()
		p.add_row(label, "%s / %s" % [Economy.fmt(have), Economy.fmt(need)],
			InfoRow.Tone.GOOD if have >= need else InfoRow.Tone.BAD)
	# planet level follows the cities: needs enough total city levels
	var lv_block := Leveling.planet_level_block(pd_lv, pp) if pd_lv != null else ""
	p.add_row("City levels", "%d / %d" % [Leveling.planet_city_levels(pd_lv, pp) if pd_lv != null else 0,
		Leveling.planet_level_req(pp.level + 1)], InfoRow.Tone.BAD if lv_block != "" else InfoRow.Tone.GOOD)
	var up_btn := p.confirm_button()
	up_btn.label_text = "UPGRADE"
	up_btn.icon_name = "upgrade"
	var lv_ok := lv_block == ""
	_live_enable(up_btn, func() -> bool:
		if not lv_ok:
			return false
		for k in cost.keys():
			if _level_cost_have(str(k)) < float(cost[k]):
				return false
		return true)
	up_btn.pressed.connect(func():
		var paid := {}   # what was actually taken, for a cancel
		for k in cost.keys():
			var k_str: String = str(k)
			if k_str == "credits":
				GameState.spend_credits(cost[k])
				paid[Economy.CREDITS] = float(cost[k])
			elif k_str.begins_with("ANY_T"):
				var tier := k_str.trim_prefix("ANY_T").to_int()
				var remain: float = cost[k]
				var available: Array[ResourceData] = []
				for rid: String in GameState.global_resources:
					var rd: ResourceData = GameState.known_resources.get(rid) as ResourceData
					if rd != null and rd.tag == ResourceData.Tag.RAW_MINERAL and rd.tier == tier and GameState.global_resources[rid] > 0:
						available.append(rd)
				available.sort_custom(func(a: ResourceData, b: ResourceData) -> bool: return a.rarity < b.rarity)
				for rd: ResourceData in available:
					var rid := rd.resource_id()
					var take: float = minf(remain, GameState.global_resources.get(rid, 0.0))
					GameState.global_resources[rid] = GameState.global_resources.get(rid, 0.0) - take
					paid[rid] = float(paid.get(rid, 0.0)) + take
					remain -= take
					if remain <= 0.01:
						break
				GameState.global_resources_changed.emit()
			else:
				GameState.consume_resource(k_str, cost[k])
				paid[k_str] = float(cost[k])
		AudioManager.play("level_up")
		pp.upgrade_paid = paid
		pp.is_upgrading = true
		pp.upgrade_progress = 0.0
		pp.upgrade_duration = 5.0 * pp.level  # Lv2=5s, Lv3=10s, etc.
		if current_data != null:
			_build_planet_overview(current_data)
		p.close()
	)

## Small rounded chip for the planet overview (size, atmosphere, modifiers, deposits).
func _info_chip(text: String, col: Color, tip_title: String, tip_body: String,
		icon: Texture2D = null) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.theme_type_variation = &"Chip"
	pc.mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if icon != null:
		var ic := TextureRect.new()
		ic.texture = icon
		ic.custom_minimum_size = Vector2(10, 10)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		ic.self_modulate = col
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(ic)
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"StatLabel"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	pc.add_child(row)
	pc.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		TooltipManager.show_tip(tip_title, tip_body))
	pc.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())
	return pc

## Tab: the selected one Neutral, the rest Default, text centred with a counter.
func _make_overview_tab_btn(label: String, count: String, is_active: bool) -> Button:
	var btn := IconButton.create_text(label,
		IconButton.Variant.NEUTRAL if is_active else IconButton.Variant.DEFAULT, count)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.toggle_mode    = true
	btn.button_pressed = is_active
	return btn

func _build_planet_overview(data: PlanetData) -> void:
	_orbit_panel_open = false
	if data == null:
		return
	# The planet view opens once a City reaches Lv 2; until then show the City.
	if not GameState.planet_view_unlocked:
		for p: POIData in data.custom_pois:
			if p.is_city() and not p.is_orbital():
				_build_city_panel(p, data)
				return
	_city_panel_poi = null
	_set_planet_hero(data)
	_nav_visit(data, {}, "")
	var panel_content := $SidePanel/Layout/PanelContent
	var old := panel_content.get_node_or_null("DistrictBuildPanel")
	if old:
		# Save active scroll position before destroying
		for child in old.get_children():
			if child is ScrollContainer:
				if (child as ScrollContainer).visible:
					_panel_scroll_pos = (child as ScrollContainer).scroll_vertical
					break
		old.name = "__freeing_district__"   # free name slot before queue_free
		old.queue_free()
		_bar_meta.clear()
		_active_slot_dropdown = null
	poi_layer.deselect_all()
	_active_district_poi = null   # overview shown — don’t auto-reopen on construction
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.set_selected_station("")

	var pp := GameState.get_planet(data.seed)

	var root := VBoxContainer.new()
	root.name = "DistrictBuildPanel"
	root.add_theme_constant_override("separation", 8)

	# ── PLANET page (stored resources live in the HUD's top bar) ─────────────
	var planet_page := VBoxContainer.new()
	planet_page.add_theme_constant_override("separation", 6)
	root.add_child(planet_page)
	if ColonyTutorial.is_simulation() and ColonyTutorial.step() == "scan":
		var scan := IconButton.create(Narrative.ui("course.scan"), "explore", IconButton.Variant.POSITIVE)
		_live_enable(scan, func() -> bool:
			return ColonyTutorial.acknowledged() and FeatureMap.has_map(data.seed) and not GameState.is_scanned(data.seed))
		scan.pressed.connect(func() -> void: _start_surface_scan(data))
		planet_page.add_child(scan)
		if ColonyTutorial.acknowledged() and not GameState.is_scanned(data.seed):
			_start_tut_node_pulse(scan)

	_overview_energy_val = null  # energy shown in top-center HUD

	# ── Pre-split POIs (needed for counts before tab section) ─────────────────
	var surface_pois: Array[POIData] = []
	var orbital_pois: Array[POIData] = []
	for poi: POIData in data.custom_pois:
		if poi.is_orbital():
			orbital_pois.append(poi)
		elif poi.is_city():
			surface_pois.append(poi)   # districts are listed inside their City

	# ── Trait slots, then the minerals ──────────────────────────────────────
	# (size and atmosphere are the hero tags above — _set_planet_hero)
	if not GameState.showcase_mode:
		planet_page.add_child(_build_trait_slots(data))
	if not Economy.raw_for_body(data).is_empty():
		var min_row := HBoxContainer.new()
		min_row.add_theme_constant_override("separation", 8)
		min_row.add_child(_key_label(Economy.RAW, "Minerals",
			"What this world's extraction buildings mine, anywhere on it."))
		var chips := HBoxContainer.new()
		chips.add_theme_constant_override("separation", 8)
		chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var found := Economy.discovered_raw_for_body(data)
		if found.is_empty():
			var unk := Label.new()
			unk.text = "Unknown: your first Production district finds them"
			unk.theme_type_variation = &"StatLabel"
			unk.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
			chips.add_child(unk)
		for r: Dictionary in found:
			var chip := HBoxContainer.new()
			chip.add_theme_constant_override("separation", 3)
			var ic := TextureRect.new()
			ic.texture = MineralIcon.make(1, r["color"])   # the game's own mineral icon
			ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			ic.custom_minimum_size = Vector2(12, 12)
			ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			chip.add_child(ic)
			var nl := Label.new()
			nl.text = String(r["name"])
			nl.theme_type_variation = &"StatLabel"
			nl.add_theme_color_override("font_color", (r["color"] as Color).lightened(0.15))
			chip.add_child(nl)
			chips.add_child(chip)
		var mq := MarqueeLabel.wrap(chips)
		mq.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		min_row.add_child(mq)
		planet_page.add_child(min_row)

	if not pp.is_colonized:
		var unc_spacer := Control.new()
		unc_spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		planet_page.add_child(unc_spacer)

		planet_page.add_child(HSeparator.new())

		if pp.is_colonizing:
			var ccard := PanelContainer.new()
			ccard.theme_type_variation = &"ItemPanel"
			ccard.custom_minimum_size = Vector2(0, 32)
			ProgressFill.attach(ccard, UIStyle.color(&"positive_stroke"),
				func() -> float: return pp.colonize_progress)

			var plabel := Label.new()
			plabel.text = "Lander in transit..." if data.planet_type == PlanetData.Type.MOON else ("Establishing..." if data.planet_type == PlanetData.Type.ASTEROID else "Colonizing...")
			plabel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			plabel.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			plabel.theme_type_variation = &"TitleLabel"
			ccard.add_child(plabel)
			planet_page.add_child(ccard)
		elif not GameState.can_play_on(data.seed):
			# post-demo inspection: other worlds can be looked at, not settled
			var note := Label.new()
			note.text = "Settling new worlds is Civilization Type 1 content, not playable in the demo. Earth and its Moon are yours."
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.theme_type_variation = &"SubLabel"
			planet_page.add_child(note)
		else:
			var outpost := data.planet_type == PlanetData.Type.MOON or data.planet_type == PlanetData.Type.ASTEROID
			var col_btn := IconButton.create("BUILD OUTPOST" if outpost else "COLONIZE", "planet", IconButton.Variant.POSITIVE)
			if data.planet_type == PlanetData.Type.MOON:
				_setup_moon_colonize_button(col_btn, data)
			else:
				col_btn.pressed.connect(func() -> void:
					_show_colonize_popup(data, pp)
				)
			planet_page.add_child(col_btn)
		
		root.size_flags_vertical = Control.SIZE_EXPAND_FILL
		panel_content.add_child(root)
		return

	if pp.lander_state == 1 and _city_count(data) == 0:
		_add_found_settlement_button(planet_page)
	# the final rocket: any Spaceport launches it, so its panel shows on every world
	if not GameState.showcase_mode and SkillTree.is_unlocked("lunar_program"):
		_ensure_objectives()   # the final rocket lives in the Objectives panel on the right

	# ── District slot indicators ─────────────────────────────────────────────
	var st := get_node_or_null("/root/SkillTree")
	var has_orbital_unlocked := false
	for p_def: DistrictDef in DistrictDef.all():
		if p_def.is_orbital and p_def.max_per_planet > 0:
			if p_def.unlock_skill == "" or (st != null and st.is_unlocked(p_def.unlock_skill)):
				has_orbital_unlocked = true
	var p_max_orbital: int = pp.max_orbital_districts

	# ── Tab bar ───────────────────────────────────────────────────────────────
	root.add_child(HSeparator.new())

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 0)
	root.add_child(tab_row)

	_inner_tab_active = "SURFACE"   # stations live in the Orbit card now
	var dist_btn:    Button = _make_overview_tab_btn("CITIES", str(Leveling.cities_used(data, pp)), true)
	var orbital_btn: Button = _make_overview_tab_btn("ORBITAL", "%d/%d" % [orbital_pois.size(), p_max_orbital],
		_inner_tab_active == "ORBITAL")
	dist_btn.visible = false   # kept for the tab logic below; the section header shows the count
	tab_row.add_child(dist_btn)
	var cities_hdr := SectionHeader.create("CITIES", "%d/%d" % [Leveling.cities_used(data, pp), pp.max_cities()])
	cities_hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tab_row.add_child(cities_hdr)

	# ── DISTRICTS scroll + page ───────────────────────────────────────────────
	var dist_scroll := ScrollContainer.new()
	dist_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	dist_scroll.size_flags_vertical    = Control.SIZE_EXPAND_FILL
	root.add_child(dist_scroll)
	_style_scroll(dist_scroll)
	var _saved_scroll := _panel_scroll_pos
	dist_scroll.call_deferred("set", "scroll_vertical", _saved_scroll)

	var districts_page := VBoxContainer.new()
	districts_page.add_theme_constant_override("separation", 8)
	districts_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dist_scroll.add_child(districts_page)

	_poi_overview_cards.clear()
	_stop_tut_panel_pulse()
	# a world reached by the lander: nothing is built (orbit or surface) until the
	# surface is scanned and the first City lands through INITIATE COLONIZATION
	var lander_pending := pp.lander_state == 1 and _city_count(data) == 0
	# the Orbit is the counterpart of the Capital: always first in the list
	if pp.orbit_level > 0:
		var orbit_card := _build_orbit_card(data, pp)
		if lander_pending:
			_lock_orbit_card(orbit_card, data)
		districts_page.add_child(orbit_card)
		districts_page.add_child(HSeparator.new())   # set apart from the Cities (playtest 30.10)
	for poi: POIData in surface_pois:
		districts_page.add_child(_build_district_overview_card(poi, data, pp, panel_content, root))

	var can_add_surface := UNLIMITED_SURFACE_DISTRICTS or surface_pois.size() < pp.max_districts
	if can_add_surface and not lander_pending:
		var add_dist_card := _build_add_district_card(data, true, false)
		districts_page.add_child(add_dist_card)
	# Tutorial: districts are added from a City's panel — point at the first City
	if TutorialManager.get_action_step_type() == "district" and districts_page.get_child_count() > 0:
		_tut_highlight_node = districts_page.get_child(0) as Control
		_start_tut_node_pulse(_tut_highlight_node)

	# ── ORBITAL scroll + page ─────────────────────────────────────────────────
	var orb_scroll := ScrollContainer.new()
	orb_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	orb_scroll.size_flags_vertical    = Control.SIZE_EXPAND_FILL
	orb_scroll.visible = false
	root.add_child(orb_scroll)
	_style_scroll(orb_scroll)
	orb_scroll.call_deferred("set", "scroll_vertical", _saved_scroll)

	var orbital_page := VBoxContainer.new()
	orbital_page.add_theme_constant_override("separation", 8)
	orbital_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	orb_scroll.add_child(orbital_page)

	for poi: POIData in orbital_pois:
		orbital_page.add_child(_build_district_overview_card(poi, data, pp, panel_content, root))

	var can_add_orbital := Leveling.orbit_districts(data).size() < Leveling.orbit_capacity(pp)
	orbital_page.add_child(_build_add_district_card(data, can_add_orbital, true))

	# ── Tab switching ─────────────────────────────────────────────────────────
	if not has_orbital_unlocked and _inner_tab_active == "ORBITAL":
		_inner_tab_active = "SURFACE"

	dist_btn.toggled.connect(func(on: bool) -> void:
		if on:
			_inner_tab_active = "SURFACE"
			orbital_btn.button_pressed = false
			dist_scroll.visible = true
			orb_scroll.visible  = false
		else:
			if _inner_tab_active == "SURFACE":
				dist_btn.set_pressed_no_signal(true))
	orbital_btn.toggled.connect(func(on: bool) -> void:
		if on:
			_inner_tab_active = "ORBITAL"
			dist_btn.button_pressed = false
			dist_scroll.visible = false
			orb_scroll.visible  = true
		else:
			if _inner_tab_active == "ORBITAL":
				orbital_btn.set_pressed_no_signal(true))
	# Restore correct visibility based on saved state
	dist_scroll.visible = (_inner_tab_active == "SURFACE")
	orb_scroll.visible  = (_inner_tab_active == "ORBITAL") and has_orbital_unlocked

	root.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# --- LEVEL UP SECTION ---
	if not ColonyTutorial.is_simulation():
		root.add_child(HSeparator.new())

	if ColonyTutorial.is_simulation():
		pass
	elif pp.is_upgrading:
		# revision 12.11: the same in-progress look as the City / Orbit level-ups
		# (the button itself, LEVELLING UP…, a striped fill), not the old card
		var up_card := IconButton.create("LEVELLING UP…", "upgrade", IconButton.Variant.POSITIVE)
		up_card.counter = "Lv %d → %d" % [pp.level, pp.level + 1]
		up_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ProgressFill.attach(up_card, UIStyle.color(&"neutral_stroke"),
			func() -> float: return pp.upgrade_progress if pp.is_upgrading else 1.0, true)
		up_card.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Planet level up",
			"Click to call it off: %d%% of what it cost comes back." % _refund_pct()))
		up_card.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		up_card.pressed.connect(func() -> void:
			TooltipManager.hide_tip()
			_ask_cancel_upgrade("planet upgrade", func() -> String:
				return Economy.cost_text(Settlement.cancel_planet_level(pp))))
		root.add_child(up_card)
	else:
		var up_btn := IconButton.create("UPGRADE PLANET  LV %d → %d" % [pp.level, pp.level + 1], "upgrade", IconButton.Variant.POSITIVE)
		var up_cost := pp.get_upgrade_cost()
		var up_items := PackedStringArray()
		for k in up_cost.keys():
			var ks := str(k)
			if ks == "credits":
				up_items.append("credits:" + HUDManager.fmt_credits(float(up_cost[k])))
			else:
				up_items.append("%s:%s" % [Economy.RAW if ks.begins_with("ANY_T") else ks, Economy.fmt(float(up_cost[k]))])
		up_btn.counter_items = up_items
		up_btn.mouse_entered.connect(func():
			TooltipManager.live(func() -> void: _show_planet_level_tip(data, pp)))
		up_btn.mouse_exited.connect(func(): TooltipManager.hide_tip())
		up_btn.pressed.connect(func(): AudioManager.play("click"); _show_level_up_popup(pp))
		root.add_child(up_btn)
		_notify_tutorial_planet_level_up_btn(up_btn)

	panel_content.add_child(root)

## Compact card for a ship in the Orbital tab.
func _build_orbital_ship_card(ship: ShipData) -> PanelContainer:
	var card := PanelContainer.new()
	card.theme_type_variation = &"ItemPanel"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_filter = Control.MOUSE_FILTER_STOP

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	card.add_child(hbox)

	# Name + status column
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 2)
	hbox.add_child(vbox)

	var name_lbl := Label.new()
	name_lbl.text = ship.ship_name
	_apply_orbitron(name_lbl, 10)
	name_lbl.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke"))
	vbox.add_child(name_lbl)

	var status_lbl := Label.new()
	status_lbl.text = "En route…" if ship.is_travelling() else "In orbit"
	_apply_orbitron(status_lbl, 8)
	status_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.75))
	vbox.add_child(status_lbl)

	# Cargo summary (icon count)
	if not ship.cargo.is_empty():
		var cargo_row := HBoxContainer.new()
		cargo_row.add_theme_constant_override("separation", 3)
		vbox.add_child(cargo_row)
		for rid: String in ship.cargo:
			var rd: ResourceData = GameState.known_resources.get(rid, null)
			if rd == null: continue
			cargo_row.add_child(_mineral_grid_card(rd, ship.cargo[rid], true))

	# Select button
	var sel_btn := IconButton.create_text("SELECT")
	sel_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	sel_btn.mouse_exited.connect(func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))

	var cap_ship := ship
	sel_btn.pressed.connect(func() -> void:
		if _orbital_layer != null and is_instance_valid(_orbital_layer):
			_orbital_layer.select_ship(cap_ship)
			# Rotate planet so the ship's current position faces the viewer (rz < 0)
			# px,pz = ship position in orbit plane (normalized)
			var px: float = cos(cap_ship.orbit_angle)
			var pz: float = sin(cap_ship.orbit_angle) * cos(cap_ship.orbit_inclination)
			# rot_target such that rx=0 and rz<0: atan2(-px, pz) + PI
			var rot_target: float = atan2(-px, pz) + PI
			_rotate_to_lon(rad_to_deg(rot_target - cap_ship.orbit_node)))
	hbox.add_child(sel_btn)

	return card

func _build_resources_section(parent: VBoxContainer, _data: PlanetData, pp: PlanetProgress) -> void:
	var sep := HSeparator.new()
	parent.add_child(sep)

	var title := Label.new()
	title.text = "RESOURCES"
	_apply_orbitron(title, 8)
	title.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
	parent.add_child(title)

	# Collect global resources with amount > 0, resolved from known_resources
	var stored_entries: Array[ResourceData] = []
	for rid: String in GameState.global_resources:
		var amt: float = GameState.global_resources[rid]
		if amt <= 0.0:
			continue
		var rd: ResourceData = GameState.known_resources.get(rid, null)
		if rd == null:
			continue
		stored_entries.append(rd)
	stored_entries.sort_custom(func(a: ResourceData, b: ResourceData) -> bool:
		return a.rarity < b.rarity if a.rarity != b.rarity else a.tier < b.tier)

	if stored_entries.is_empty():
		var none_lbl := Label.new()
		none_lbl.text = "No resources stored"
		_apply_orbitron(none_lbl, 8)
		none_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
		parent.add_child(none_lbl)
		return

	var grid := HFlowContainer.new()
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	for rd: ResourceData in stored_entries:
		var stored: float = GameState.global_resources.get(rd.resource_id(), 0.0)
		grid.add_child(_mineral_grid_card(rd, stored, true, "", pp))
	parent.add_child(grid)

## Station cards: stations don't level, so a station glyph instead of a level.
func _station_tile() -> PanelContainer:
	var tile := PanelContainer.new()
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.custom_minimum_size = Vector2(40, 40)
	tile.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tile.theme_type_variation = &"IconCell"
	var l := Label.new()
	l.text = "⊙"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	tile.add_child(l)
	return tile

## Coloured "LV / n" tile for district and City cards (gold rim for a City).
func _level_badge(lv: int, _is_city: bool) -> PanelContainer:
	var col := Leveling.level_color(lv)
	var tile := PanelContainer.new()
	tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.custom_minimum_size = Vector2(40, 40)
	tile.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tile.theme_type_variation = &"Badge"
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", -2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tile.add_child(v)
	var cap := Label.new()
	cap.text = "LV"
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply_orbitron(cap, 7)
	cap.add_theme_color_override("font_color", Color(col, 0.8))
	v.add_child(cap)
	var num := Label.new()
	num.text = str(lv)
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply_orbitron(num, 18)
	num.add_theme_color_override("font_color", col.lightened(0.2))
	v.add_child(num)
	return tile

## `as_capital`: a City shown as its Capital District (inside the City panel);
## otherwise a City card opens the City panel.
## Look and layout: scenes/ui/components/ListItem.tscn.
func _build_district_overview_card(poi: POIData, planet: PlanetData, pp: PlanetProgress,
		_panel_content: VBoxContainer, _root: VBoxContainer, as_capital: bool = false) -> Control:
	var as_city := poi.is_city() and not as_capital
	var lv: int = Leveling.city_level(pp, poi) if as_city else pp.district_levels.get(poi.label, 1)
	var title := (poi.capital_shown_name() if as_capital else poi.shown_name()).to_upper()
	# the Capital's role stays readable next to its lore name
	var card := ListItem.create(title, _district_icon(poi, as_city, as_capital),
		"" if poi.is_orbital() else ("Capital  //  Level %d" if as_capital else "Level %d") % lv)
	card.set_meta("poi_label", poi.label)
	_poi_overview_cards[poi.label] = card
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var district_buildings := pp.buildings_in_district(poi.label)
	var total_size: int = 0
	for eb: Dictionary in district_buildings:
		total_size += eb.get("amount", 1)
	if poi.is_orbital():
		var odef := ProductionManager.district_def(poi)
		if Leveling.is_orbit_city(planet, poi):
			card.description = "Orbit City  //  the Orbit's centre"
			if not poi.constructing:
				card.stats = _income_stats(pp, poi)
		elif odef != null and not odef.planet_support.is_empty():
			# its planet-wide boosts as icon chips (+10% per resource), then its size
			card.badge = "Level %d" % int(pp.district_levels.get(poi.label, 1))
			var sup := PackedStringArray()
			for rid: String in odef.planet_support:
				sup.append("%s:+%d%%" % [rid, roundi(float(odef.planet_support[rid]) * 100.0)])
			sup.append("factory:Size %d" % total_size)
			card.stats = sup
		else:
			card.description = "Station  //  %d module%s" % [total_size, "" if total_size == 1 else "s"]
	else:
		var stats := PackedStringArray()
		if as_city:
			var n_children := 0
			for child: POIData in planet.custom_pois:
				if child.parent_city == poi.label:
					n_children += 1
			stats.append("district:%d" % n_children)
		if not as_city:   # a City card shows its districts, not the Capital's building count
			stats.append("factory:Size %d" % total_size)
		if not poi.constructing and ProductionManager.district_def(poi) != null:
			stats.append_array(_income_stats(pp, poi))
		card.stats = stats
	card.cycle = _district_cycle_text(pp, poi)

	# production cycle (stock income only) / construction / levelling bar
	var c_poi := poi
	var p_seed := planet.seed
	var cancel_btn: IconButton = null
	if poi.constructing:
		card.description = "Constructing..."
		card.stats = PackedStringArray()
		_poll_progress(card, func() -> float: return c_poi.construct_progress, _poi_bar_color(poi), true)
		# a visible way back (playtest 30.10): cancel it for a full refund; ✖ sits beside the card
		if Settlement.cancel_district_block(planet, poi) == "":
			cancel_btn = IconButton.create("", "cancel", IconButton.Variant.NEGATIVE)   # icon only; the tip says what it does
			cancel_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			cancel_btn.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Cancel construction", "Stops building it and gives everything back."))
			cancel_btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
			cancel_btn.pressed.connect(func() -> void:
				TooltipManager.hide_tip()
				_cancel_district(c_poi))
	elif as_city and pp.city_upgrading.has(poi.label):
		card.description = "City levelling up…"
		card.stats = PackedStringArray()
		_poll_progress(card, func() -> float: return float(pp.city_upgrading.get(c_poi.label, 1.0)), _poi_bar_color(poi), true)
	elif not as_city and pp.is_district_upgrading(poi.label):
		_poll_progress(card, func() -> float: return float(pp.district_upgrading.get(c_poi.label, 1.0)), _poi_bar_color(poi), true)
	elif not poi.is_orbital() and ProductionManager.district_def(poi) != null:
		var d_inc := ProductionManager.district_income_shown(pp, poi)
		if ProductionManager._has_stock_income(d_inc):
			var cyc_col := _poi_bar_color(poi)   # the district's colour on the globe (revision 12.11)
			_poll_progress(card, func() -> float: return ProductionManager.base_progress(p_seed, c_poi.label), cyc_col)

	var cap_poi    := poi
	var cap_planet := planet
	# an Orbital's chips (+10% …) say "planet-wide" on hover
	var support_tip := ""
	var s_def := ProductionManager.district_def(poi) if poi.is_orbital() and not Leveling.is_orbit_city(planet, poi) else null
	if s_def != null and not s_def.planet_support.is_empty():
		var lines := PackedStringArray()
		for rid: String in s_def.planet_support:
			lines.append("%s +%d%% %s" % [UIIcons.bb(rid, 12), roundi(float(s_def.planet_support[rid]) * 100.0), Economy.display_name(rid)])
		support_tip = "Planet-wide boost, across this whole world:\n" + "\n".join(lines)
	card.mouse_entered.connect(func() -> void:
		AudioManager.play("hover")
		if cap_poi.constructing:
			TooltipManager.show_tip("Constructing", "This District is not fully operational yet.\nBuild time: %.0fs" % cap_poi.construct_duration)
		elif support_tip != "":
			TooltipManager.show_tip(card.title, support_tip)
		CursorManager.set_state(CursorManager.State.POINTER))
	card.mouse_exited.connect(func() -> void:
		TooltipManager.hide_tip()
		CursorManager.set_state(CursorManager.State.NORMAL))
	card.pressed.connect(func() -> void:
		if ColonyTutorial.is_simulation():
			return
		AudioManager.play("click")
		if cap_poi.is_orbital():
			# Rotate planet so station faces camera, then highlight.
			# Derive equatorial longitude by inverting _project_poi: rx=0, rz<0.
			if _orbital_layer != null and is_instance_valid(_orbital_layer):
				_orbital_layer.set_selected_station(cap_poi.label)
			var eq_lon: float = rad_to_deg(
				atan2(cos(cap_poi.orbit_angle),
					-sin(cap_poi.orbit_angle) * cos(cap_poi.orbit_inclination))
				- cap_poi.orbit_node)
			_rotate_to_lon(eq_lon)
		else:
			_select_district_on_planet(cap_poi.label)
		_frame_poi(cap_poi)
		if cap_poi.constructing:
			TooltipManager.show_tip("Constructing", "This District is not fully operational yet.\nBuild time: %.0fs" % cap_poi.construct_duration)
			return
		if as_city:
			ColonyTutorial.note("city_need")
			_build_city_panel(cap_poi, cap_planet)
		else:
			if cap_poi.is_city():
				ColonyTutorial.note("capital_need")
			_build_district_panel(cap_poi, cap_planet))
	if ColonyTutorial.is_simulation() and ColonyTutorial.acknowledged() and not poi.constructing:
		var step := ColonyTutorial.step()
		if (poi.is_city() and ((as_city and step == "city_need") \
				or (not as_city and step == "capital_need"))) or ColonyTutorial.course_build_site(planet, poi):
			_start_tut_node_pulse(card)
	if cancel_btn == null:
		return card
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(card)
	row.add_child(cancel_btn)
	return row

## Icon for a city / district card from its kind (UIIcons names).
func _district_icon(poi: POIData, as_city: bool, as_capital: bool) -> String:
	if poi.is_orbital():
		return "rocket"
	if as_city:
		return "city"
	if as_capital:
		return "capital"
	match poi.type_tag:
		"generator":   return "energy"
		"mining":      return "production"
		"residential": return "population"
		"commercial":  return "credits"
		"science":     return "science"
	return "district"

## The district's base-income cycle for its card ("20s"), "" when it makes
## nothing stored per cycle (housing / energy only).
func _district_cycle_text(pp: PlanetProgress, poi: POIData) -> String:
	var ddef := ProductionManager.district_def(poi)
	if ddef == null or poi.constructing:
		return ""
	var inc := ProductionManager.district_income_shown(pp, poi) if poi.label != "" \
		else ProductionManager.district_income_raw(current_data, poi)
	for id: String in inc:
		if id != Economy.ENERGY and id != Economy.POPULATION and float(inc[id]) > 0.0:
			return ProductionManager.cycle_text(ProductionManager.district_cycle_sec(ddef))
	return ""

## Cycle as tooltip BBCode: the cycle icon and its length, dimmed. It leads
## every row of per-cycle flows (playtest 31.10): "⟳ 20s  +9 −18" reads as
## "each cycle", apart from the one-time cost on the right.
static func _cycle_bb(sec: float) -> String:
	return UIIcons.bb("calendar", 11, Color(BB_DIM)) + _bb(" " + ProductionManager.cycle_text(sec), BB_DIM)

## ListItem stats for a district's own income, per cycle: "credits:+30", "energy:+6" …
func _income_stats(pp: PlanetProgress, poi: POIData) -> PackedStringArray:
	var out := PackedStringArray()
	var ddef := ProductionManager.district_def(poi)
	if ddef == null:
		return out
	var inc := ProductionManager.district_income_shown(pp, poi) if not poi.constructing and poi.label != "" \
		else ProductionManager.district_income_raw(current_data, poi)
	for id: String in inc:
		var v: float = inc[id]
		match id:
			Economy.ENERGY:     out.append("energy:+%s" % BuildingDef._num(snappedf(v, 0.1)))
			Economy.POPULATION: out.append("population:+%s" % Economy.fmt(v))
			_: out.append("%s:+%s" % [id, BuildingDef._num(snappedf(v, 0.1))])
	return out

## A district's / City's progress bars in the panels take the colour of its
## marker on the globe (revision 12.11): Residential green, Science blue …,
## a City gold.
static func _poi_bar_color(poi: POIData) -> Color:
	return POILayerScript._marker_color(poi.type_tag if poi != null else "")

## Keeps a ListItem's bar on `progress` (0..1), polled a few times a second.
## `striped`: building / levelling (crawling stripes), unlike a production cycle's plain fill.
func _poll_progress(item: ListItem, progress: Callable, col: Color, striped := false) -> void:
	item.progress_color = col
	item.progress_striped = striped
	item.progress = clampf(float(progress.call()), 0.0, 1.0)
	var t := Timer.new()
	t.wait_time = 0.1
	t.autostart = true
	t.timeout.connect(func() -> void: item.progress = clampf(float(progress.call()), 0.0, 1.0))
	item.add_child(t)

func _style_scroll(sc: ScrollContainer) -> void:
	# Thin, non-overlapping scrollbar styled to match the dark UI
	# look comes from VScrollBar in voidle_theme.tres
	var vsb := sc.get_v_scroll_bar()
	vsb.custom_minimum_size = Vector2(4, 0)

func _select_district_on_planet(label: String) -> void:
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.set_selected_station("")
	for i in poi_layer._pois.size():
		if poi_layer._pois[i].get("label", "") == label:
			poi_layer.select_poi(i)
			return

## parent == null on the planet overview (founds a City); a City → adds a district under it.
func _build_add_district_card(data: PlanetData, enabled: bool, orbital_only: bool = false,
		parent: POIData = null) -> VBoxContainer:
	var wrapper := VBoxContainer.new()
	var has_room := enabled
	if ColonyTutorial.is_simulation():
		if orbital_only:
			return wrapper
		enabled = enabled and ColonyTutorial.permits_district(
			int(ColonyTutorial.DISTRICTS.get(ColonyTutorial.step(), -1))) \
			and (parent != null or ColonyTutorial.step() == "city")
	wrapper.add_theme_constant_override("separation", 0)
	wrapper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Orbital tab: don't show the card at all when slots are full
	if orbital_only and not enabled:
		return wrapper
	# Planet overview: no free City slot and no Orbit to found → no card;
	# the planet level-up button below says what opens the next City
	if parent == null and not orbital_only and not GameState.showcase_mode:
		var slot_pp := GameState.get_planet(data.seed)
		if slot_pp != null and Leveling.cities_used(data, slot_pp) >= slot_pp.max_cities() \
				and not _orbit_option_visible(data):
			return wrapper

	# NEW CITY / ADD DISTRICT: a Neutral IconButton (scenes/ui/components/IconButton.tscn)
	var txt := Narrative.ui("course.no_slots").to_upper()
	if has_room:
		if orbital_only or parent != null:
			txt = Narrative.ui("course.add_district")
		else:
			txt = Narrative.ui("course.found_city" if ColonyTutorial.is_simulation() else "course.new_city")
	var card := IconButton.create(txt, "new", IconButton.Variant.NEUTRAL)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.disabled = not enabled
	wrapper.add_child(card)
	if enabled and ColonyTutorial.is_simulation():
		_start_tut_node_pulse(card)

	var founds_city := parent == null and not orbital_only
	if founds_city:   # the cost and what's in the way, before the player tries
		card.counter_items = _cost_items({Economy.CREDITS: DistrictDef.placement_cost(DistrictDef.find(DistrictDef.Type.CITY), data)})
		card.mouse_entered.connect(func() -> void: TooltipManager.live(func() -> void: _show_found_city_tip(data)))
		card.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	if enabled:
		card.mouse_entered.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.POINTER))
		card.mouse_exited.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.NORMAL))
		# Dropdown — an overlay on its own layer, so it never pushes the panel around
		var dropdown_ref: Array[Node] = [null]
		var cap_data  := data
		var cap_card  := card
		card.pressed.connect(func() -> void:
			AudioManager.play("click")
			if ColonyTutorial.is_simulation() and founds_city:
				_maybe_require_first_city(true)
				return
			# Toggle
			if dropdown_ref[0] != null and is_instance_valid(dropdown_ref[0]):
				dropdown_ref[0].queue_free()
				dropdown_ref[0] = null
				return
			# Only one choice (founding a City until other city kinds exist): start placing at once
			var opts := _district_options(cap_data, orbital_only, parent)
			if not ColonyTutorial.is_simulation() and opts.size() == 1 and not orbital_only \
					and not (parent == null and _orbit_option_visible(cap_data)):
				if opts[0].is_system_anchor() and _found_city_block(cap_data) != "":
					AudioManager.play("error")
					_show_found_city_tip(cap_data)
					return
				_begin_district_placement(opts[0], parent)
				return
			var layer := CanvasLayer.new()
			layer.layer = 232 if ColonyTutorial.is_simulation() else 205
			layer.set_meta("left_panel_dropdown", true)
			add_child(layer)
			var shade := Control.new()
			shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			shade.mouse_filter = Control.MOUSE_FILTER_STOP
			shade.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
					if is_instance_valid(layer):
						layer.queue_free()
					dropdown_ref[0] = null)
			layer.add_child(shade)
			var dd := _build_district_type_dropdown(cap_data, null, dropdown_ref, orbital_only, parent)
			layer.add_child(dd)
			RowReveal.play(dd, 1.0, true)   # the district types come in one by one
			dropdown_ref[0] = layer
			var r := cap_card.get_global_rect()
			dd.custom_minimum_size = Vector2(r.size.x, 0)
			dd.position = Vector2(r.position.x, r.end.y + 2.0)
			_notify_tutorial_district_type_dropdown(dd)
			# After layout: if it runs off the bottom, open upward instead
			await get_tree().process_frame
			if is_instance_valid(dd):
				var vp_h := get_viewport().get_visible_rect().size.y
				if dd.position.y + dd.size.y > vp_h - 8.0:
					dd.position.y = maxf(8.0, r.position.y - dd.size.y - 2.0))

	return wrapper

## Why a new City can't be founded right now ("" when it can).
func _found_city_block(data: PlanetData) -> String:
	var pp := GameState.get_planet(data.seed)
	if Leveling.cities_used(data, pp) >= pp.max_cities():
		return "No free City slot: Planet Lv %d supports %d. Level the planet up." % [pp.level, pp.max_cities()]
	var cost := DistrictDef.placement_cost(DistrictDef.find(DistrictDef.Type.CITY), data)
	if GameState.credits < cost:
		return "Not enough credits: need %s, have %s." % [HUDManager.fmt_credits(cost), HUDManager.fmt_credits(GameState.credits)]
	return ""

## The standard build tip (playtest 31.10) — the same for buildings, districts
## and Cities: the description and notes in the body; the bottom row has what
## it makes with its cycle on the left and the cost in the bottom-right corner.
func _show_build_tip(title: String, body: Variant, makes: Dictionary, cycle_sec: float, cost_bb: String, ok := true) -> void:
	var made: Array[String] = []
	var stock := false
	for id: String in makes:
		made.append(_res_bb(id, float(makes[id])))
		stock = stock or (id != Economy.ENERGY and id != Economy.POPULATION)
	TooltipManager.show_tip(title, body)
	TooltipManager.set_footer((_cycle_bb(cycle_sec) + "   " if stock and cycle_sec > 0.0 else "") + "   ".join(made), cost_bb, ok)

func _show_found_city_tip(data: PlanetData) -> void:
	var pp := GameState.get_planet(data.seed)
	var cdef := DistrictDef.find(DistrictDef.Type.CITY)
	var cost := DistrictDef.placement_cost(cdef, data)
	var lines: Array[String] = ["Pick a site on the planet for a new City.",
		"",
		"%s %d / %d" % [UIIcons.bb("city", 11, Color(0.78, 0.82, 0.92)), Leveling.cities_used(data, pp), pp.max_cities()],
		_bb("Each City costs more than the last.", BB_DIM)]
	var block := _found_city_block(data)
	if block != "":
		lines.append("")
		lines.append(_bb("➡ " + block, BB_BAD))
	var makes := {}
	for id: String in cdef.base_outputs:
		makes[id] = cdef.base_output(id, data)
	var base_housing := ColonyTutorial.CITY_HOUSING if ColonyTutorial.active() else Balance.cfg.city_base_pop
	makes[Economy.POPULATION] = float(makes.get(Economy.POPULATION, 0.0)) \
		+ base_housing * Economy.income_multiplier(Economy.POPULATION)
	_show_build_tip("Found City", "\n".join(lines), makes, ProductionManager.district_cycle_sec(cdef), _cost_bb(cost, 0, data, pp),
		GameState.credits >= cost)

## District types the add card offers: the planet overview founds Cities, a
## City's panel adds the other districts, the orbital tab stations.
func _district_options(data: PlanetData, orbital_only: bool, parent: POIData) -> Array[DistrictDef]:
	var out: Array[DistrictDef] = []
	for def: DistrictDef in DistrictDef.for_planet(data.planet_type):
		if not ColonyTutorial.is_simulation() and not ColonyTutorial.permits_district(def.id):
			continue
		if def.is_orbital != orbital_only or def.is_orbit_city:
			continue   # the Orbit City comes with the Orbit, never as a district
		if def.unlock_skill != "" and not get_node("/root/SkillTree").is_unlocked(def.unlock_skill):
			continue
		if not orbital_only and def.is_system_anchor() != (parent == null):
			continue
		out.append(def)
	return out

func _build_district_type_dropdown(data: PlanetData, _anchor: VBoxContainer,
		dropdown_ref: Array[Node], orbital_only: bool = false, parent: POIData = null) -> PanelContainer:
	var dd := PanelContainer.new()
	dd.theme_type_variation = &"TooltipPanel"

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	dd.add_child(vbox)
	for def: DistrictDef in _district_options(data, orbital_only, parent):
		vbox.add_child(_build_district_type_row(data, def, dropdown_ref, parent))
	if parent == null and not orbital_only and _orbit_option_visible(data):
		vbox.add_child(_build_orbit_type_row(data, dropdown_ref))
	return dd

func _build_district_type_row(data: PlanetData, def: DistrictDef,
		dropdown_ref: Array[Node], parent: POIData = null) -> Control:
	var btn := IconButton.create(def.display_name.to_upper(), _district_def_icon(def))
	btn.set_meta("district_def_id", int(def.id))
	if ColonyTutorial.is_simulation() and ColonyTutorial.permits_district(def.id):
		_start_tut_node_pulse(btn)
	var parent_label := parent.label if parent != null else ""
	var cost: float = DistrictDef.placement_cost(def, data, parent_label)
	var pop_need := Economy.founding_pop(def, data, parent_label)
	btn.counter_items = _cost_items({Economy.CREDITS: cost}, pop_need)
	var at_limit: bool
	if def.is_orbital:
		var pp2 := GameState.get_planet(data.seed)
		at_limit = pp2 == null or Leveling.orbit_districts(data).size() >= Leveling.orbit_capacity(pp2)
	else:
		at_limit = def.max_per_planet > 0 and DistrictDef.count_on_planet(def, data) >= def.max_per_planet
		if def.is_system_anchor():
			at_limit = at_limit or Leveling.cities_used(data, GameState.get_planet(data.seed)) >= GameState.get_planet(data.seed).max_cities()

	var cap_limit := at_limit
	_live_enable(btn, func() -> bool:
		return ColonyTutorial.permits_district(def.id) \
			and Economy.can_pay(DistrictDef.placement_full_cost(def, data, parent_label)) and not cap_limit)

	var type_tip := func() -> void:
		# re-read on every refresh: credits and housing change while it is up
		var full_cost_now := DistrictDef.placement_full_cost(def, data, parent_label)
		var t_title = def.display_name
		var t_desc = def.description
		if at_limit:
			var _pp_lim := GameState.get_planet(data.seed)
			var _lim: int = (Leveling.orbit_capacity(_pp_lim) if _pp_lim != null else 1) if def.is_orbital else def.max_per_planet
			if def.is_system_anchor():
				t_desc += "\n\n[color=orange]Planet Lv %d supports %d cit%s. Level the planet up to found more.[/color]" % [
					_pp_lim.level, _pp_lim.max_cities(), "y" if _pp_lim.max_cities() == 1 else "ies"]
			else:
				t_desc += "\n\n[color=gray]Already built (limit: %d)[/color]" % _lim
		elif not Economy.can_pay(full_cost_now):
			t_desc += "\n\n[color=red]%s[/color]" % Economy.cost_block(full_cost_now)
		var cost_now := DistrictDef.placement_cost(def, data, parent_label)
		if def.is_orbital and not def.prefab.is_empty():
			var counts := {}
			for it: Array in DistrictDef.prefab_items(def):
				counts[it[0]] = int(counts.get(it[0], 0)) + 1
			var parts: Array[String] = []
			for bid: String in counts:
				var bd := BuildingDef.find(bid)
				parts.append("%d× %s (T%d)" % [counts[bid], bd.display_name if bd else bid, bd.tier if bd else 0])
			t_desc += "\n\nComes with: " + ", ".join(parts) + "\n" + _bb("Pick their tier with − / + beside this row.", BB_DIM)
		# bottom row (playtest 31.10): what it makes and its cycle on the left,
		# the cost in the bottom-right corner
		var made: Array[String] = []
		var stock := false
		for oid: String in def.base_outputs:
			made.append(_res_bb(oid, def.base_output(oid, data)))
			stock = stock or (oid != Economy.ENERGY and oid != Economy.POPULATION)
		var foot_l := (_cycle_bb(ProductionManager.district_cycle_sec(def)) + "   " if stock else "") + "   ".join(made)
		var foot_r := _cost_bb(cost_now, pop_need, data, GameState.get_planet(data.seed))
		var mats_now := DistrictDef.placement_materials(def, data)
		if not mats_now.is_empty():
			foot_r += "  " + _full_cost_bb(mats_now, 0, data, GameState.get_planet(data.seed))
		if pop_need > 0 and Economy.free_population(data, GameState.get_planet(data.seed)) < pop_need:
			t_desc += "\n\n[color=orange]Population will exceed housing: output drops until you build more homes.[/color]"
		TooltipManager.show_tip(t_title, t_desc)
		TooltipManager.set_footer(foot_l, foot_r, Economy.can_pay(full_cost_now))
	btn.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		TooltipManager.live(type_tip))
	btn.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())

	var cap_def  := def
	var cap_data := data
	btn.pressed.connect(func() -> void:
		if dropdown_ref[0] != null and is_instance_valid(dropdown_ref[0]):
			dropdown_ref[0].queue_free()
			dropdown_ref[0] = null
		TooltipManager.hide_tip()
		# Surface districts: the player picks the site; credits are spent on placement.
		if not cap_def.is_orbital:
			ColonyTutorial.brief_district_placement(func() -> void: _begin_district_placement(cap_def, parent))
			return
		# an Orbit district is paid together with its prefab buildings (§6.3)
		if not Economy.pay(DistrictDef.placement_full_cost(cap_def, cap_data)):
			AudioManager.play("error")
			return
		_spawn_district(cap_data, cap_def.suggest_name(cap_data), cap_def))

	if def.is_orbital and not def.prefab.is_empty():
		return _with_prefab_stepper(btn, def, data, parent_label, pop_need)
	return btn

## An Orbit district's build-list row with a prefab tier stepper: [row][−][T1][+].
## The tier changes which starter buildings come with it and what it costs.
func _with_prefab_stepper(btn: IconButton, def: DistrictDef, data: PlanetData, parent_label: String,
		pop_need: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(btn)
	var tier_lbl := Label.new()
	tier_lbl.custom_minimum_size = Vector2(22, 0)
	tier_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tier_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var refresh := func() -> void:
		var t := int(DistrictDef.prefab_tier.get(int(def.id), 0))
		tier_lbl.text = "T%d" % t
		btn.counter_items = _cost_items({Economy.CREDITS: DistrictDef.placement_cost(def, data, parent_label)}, pop_need)
	var step := func(d: int) -> void:
		var t := clampi(int(DistrictDef.prefab_tier.get(int(def.id), 0)) + d, 0, DistrictDef.prefab_max_tier(def))
		DistrictDef.prefab_tier[int(def.id)] = t
		AudioManager.play("click")
		refresh.call()
	var minus := IconButton.create_text("−", IconButton.Variant.NEGATIVE)
	var plus := IconButton.create_text("+", IconButton.Variant.POSITIVE)
	minus.pressed.connect(func() -> void: step.call(-1))
	plus.pressed.connect(func() -> void: step.call(1))
	for b: Control in [minus, tier_lbl, plus]:
		b.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Starter buildings",
			"Which tier of buildings this district comes with (only researched tiers)."))
		b.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	tier_lbl.mouse_filter = Control.MOUSE_FILTER_STOP
	row.add_child(minus)
	row.add_child(tier_lbl)
	row.add_child(plus)
	refresh.call()
	return row

func _on_district_clicked(index: int, _data: Dictionary) -> void:
	if GameState.showcase_mode or index >= poi_layer._pois.size():
		return
	AudioManager.play("district_hover")
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.set_selected_station("")
	var poi_dict: Dictionary = poi_layer._pois[index]
	var poi_label: String    = poi_dict.get("label", "")
	if current_data == null:
		return
	# Find matching POIData
	var poi: POIData = null
	for pd: POIData in current_data.custom_pois:
		if pd.label == poi_label:
			poi = pd
			break
	if poi == null:
		return
	if not ColonyTutorial.allows_panel_pick(current_data, poi, false, _city_panel_poi != poi):
		return
	var now := Time.get_ticks_msec()
	var is_double := poi.label == _last_click_label and now - _last_click_ms <= DOUBLE_CLICK_MS
	_last_click_ms = 0 if is_double else now
	_last_click_label = poi.label
	if is_double and not poi.is_orbital():
		_focus_city(_city_of(poi))
		return   # the first click already chose the panel
	if poi.constructing:
		TooltipManager.show_tip("Constructing", "This District is not fully operational yet.\n%d%% built // %.0fs total\n\nRight-click it to cancel (full refund)." % [
			int(poi.construct_progress * 100.0), poi.construct_duration])
		_hide_tip_when_mouse_leaves(get_viewport().get_mouse_position())
		return
	_reveal_panel()   # selecting a district brings the side panel back
	# A City's marker always opens the City (playtest 23.10: one click meaning
	# two things was confusing). Its Capital District opens from the City panel's
	# Capital card or the right-click menu.
	if poi.is_city():
		ColonyTutorial.note_city_panel()
		ColonyTutorial.note("city_marker")
		ColonyTutorial.note("city_need")
		_build_city_panel(poi, current_data)
		if ColonyTutorial.is_simulation():
			_rebuild_lens_bar()
	else:
		_build_district_panel(poi, current_data)
		if ColonyTutorial.is_simulation():
			var pp := GameState.get_planet(current_data.seed)
			if pp.slots_used_in_district(poi.label) >= pp.district_slots(poi):
				ColonyTutorial.note("residential_need")
				ColonyTutorial.note("remove_need")
				ColonyTutorial.note("energy_need")

## The Capital badge beside a City's marker: opens that City's Capital District.
func _on_capital_clicked(index: int) -> void:
	if GameState.showcase_mode or current_data == null or index >= poi_layer._pois.size():
		return
	var poi := _find_poi(current_data, String(poi_layer._pois[index].get("label", "")))
	if poi == null or poi.constructing:
		return
	if not ColonyTutorial.allows_panel_pick(current_data, poi, true):
		return
	if _orbital_layer != null and is_instance_valid(_orbital_layer):
		_orbital_layer.set_selected_station("")
	_reveal_panel()
	ColonyTutorial.note("capital_marker")
	ColonyTutorial.note("capital_need")
	_build_district_panel(poi, current_data)

## Hides a click tooltip once the mouse moves away from where it was shown
## (or after a few seconds) — map clicks have no mouse_exited to do it.
func _hide_tip_when_mouse_leaves(at: Vector2) -> void:
	var t0 := Time.get_ticks_msec()
	while is_inside_tree():
		await get_tree().process_frame
		if get_viewport().get_mouse_position().distance_to(at) > 24.0 or Time.get_ticks_msec() - t0 > 3000:
			TooltipManager.hide_tip()
			return

## The City a district belongs to (itself for a City).
func _city_of(poi: POIData) -> POIData:
	if poi.is_city() or poi.parent_city == "" or current_data == null:
		return poi
	var c := _find_poi(current_data, poi.parent_city)
	return c if c != null else poi

## Spins the globe to the middle of a City and its districts and zooms in so
## their icons show (CITY_FOCUS_ZOOM; never zooms back out if already closer).
func _focus_city(city: POIData) -> void:
	if city == null or current_data == null:
		return
	var n := _city_center(city)
	if n == Vector3.ZERO:
		return
	AudioManager.play("click")
	_focus_on_site(rad_to_deg(atan2(n.z, n.x)), rad_to_deg(asin(clampf(n.y, -1.0, 1.0))), 0.5)
	# Anchor on the globe's centre so the zoom doesn't fight the spin.
	_set_zoom_target(maxf(_zoom_target, CITY_FOCUS_ZOOM),
		planet_renderer.global_position + planet_renderer.size * 0.5)

static func _lonlat_dir(lon_deg: float, lat_deg: float) -> Vector3:
	var lon := deg_to_rad(lon_deg)
	var lat := deg_to_rad(lat_deg)
	return Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon))

## Unit vector to the middle of a City and its surface districts (ZERO if none).
func _city_center(city: POIData) -> Vector3:
	var sum := Vector3.ZERO
	for p: POIData in current_data.custom_pois:
		if p == city or (p.parent_city == city.label and not p.is_orbital()):
			sum += _lonlat_dir(p.lon_deg, p.lat_deg)
	return sum.normalized() if sum.length_squared() > 1e-6 else Vector3.ZERO

## Left-panel picks: turn the camera to the picked thing and ease the zoom to
## its size — a City with all its districts in view, one district (and its
## buildings) closer, an orbital station / the whole planet out to the globe.
const FRAME_VIEW_FRAC: float = 0.32   # a framed area fills this much of the view height

func _frame_poi(poi: POIData) -> void:
	if poi == null or current_data == null:
		return
	if poi.is_orbital():
		_frame_zoom(ZOOM_MIN)
		return
	var spacing := TerrainSampler.min_spacing_deg(current_data)
	var dir := _lonlat_dir(poi.lon_deg, poi.lat_deg)
	var radius_deg := spacing * 1.8   # a district with its neighbours around it
	if poi.is_city():
		var c := _city_center(poi)
		if c != Vector3.ZERO:
			dir = c
		var spread := 0.0
		for p: POIData in current_data.custom_pois:
			if p == poi or (p.parent_city == poi.label and not p.is_orbital()):
				spread = maxf(spread, rad_to_deg(dir.angle_to(_lonlat_dir(p.lon_deg, p.lat_deg))))
		radius_deg = spread + spacing * 0.75
	_focus_on_site(rad_to_deg(atan2(dir.z, dir.x)), rad_to_deg(asin(clampf(dir.y, -1.0, 1.0))), 0.5)
	# Planet radius on screen is view_h * _base_radius * zoom; pick the zoom that
	# puts the area's edge FRAME_VIEW_FRAC/2 of the view height from the centre.
	var z := FRAME_VIEW_FRAC * 0.5 / (_base_radius * maxf(sin(deg_to_rad(minf(radius_deg, 80.0))), 0.01))
	# never so far out that districts hide, nor into the "city view" where markers fade
	_frame_zoom(clampf(z, ZOOM_BORDER_FULL, _zoom_max() * 0.78))

func _frame_zoom(z: float) -> void:
	# anchored on the globe's centre so the zoom doesn't fight the spin
	_set_zoom_target(z, planet_renderer.global_position + planet_renderer.size * 0.5)

## pm_key -> { "fill": Control, "prog": Array[float] }
var _bar_meta: Dictionary = {}
var _active_slot_dropdown: Control = null
var _dd_layer: CanvasLayer = null  # CanvasLayer overlay for slot dropdown (always on top)

func _is_at_edge() -> bool:
	var mouse := get_viewport().get_mouse_position()
	var vp    := get_viewport().get_visible_rect().size
	const EDGE := 40.0
	return mouse.x < EDGE or mouse.y < EDGE or mouse.x > vp.x - EDGE or mouse.y > vp.y - EDGE

## "+146 cr" rises from the district that made it and follows the globe as it
## turns (hidden while that side faces away). Nothing shows for output without a district.
func _on_resource_produced(planet_seed: int, poi_label: String, text: String, color: Color, icon: Texture2D) -> void:
	if current_data == null or current_data.seed != planet_seed:
		return
	var poi := _find_poi(current_data, poi_label)
	if poi != null and not poi.is_orbital():
		poi_layer.spawn_floating_text(poi.lon_deg, poi.lat_deg, text, color, 14, icon)
	if _active_district_poi != null:
		_refresh_district_energy_lbl()

func _on_production_update(_planet_seed: int, key: String, progress: float) -> void:
	if not _bar_meta.has(key):
		return
	var m: Dictionary = _bar_meta[key]
	var item: ListItem = m.get("item", null)
	for extra in m.get("also", []):
		if is_instance_valid(extra):
			(extra as ListItem).progress = progress
	if is_instance_valid(item):
		item.progress = progress
		# construction: the percentage — the status line otherwise updates via building_ticked
		if m.get("construction", false):
			item.description = "Constructing...  %d%%" % int(progress * 100)
		return
	if m.has("prog"):
		(m["prog"] as Array)[0] = progress
	var fc: Control = m.get("fill", null)
	if is_instance_valid(fc):
		fc.queue_redraw()

func _on_building_ticked_night(planet_seed: int, key: String) -> void:
	if current_data != null and current_data.seed == planet_seed:
		_update_poi_night_sizes(current_data)
		_refresh_poi_lights(current_data)
	if _bar_meta.has(key):
		var fc: Control = _bar_meta[key].get("fill", null)
		if is_instance_valid(fc):
			fc.queue_redraw()
		_refresh_bar_label_status(key)
		
	# Energy ratio can change when any building starts/stops.
	# Refresh all slowed_lbl visibilities for the whole planet to ensure UI consistency.
	var er := ProductionManager.get_energy_ratio(planet_seed)
	for k: String in _bar_meta:
		var m: Dictionary = _bar_meta[k]
		if m.get("planet_seed", -1) == planet_seed:
			var sl: Label = m.get("slowed_lbl", null)
			if is_instance_valid(sl):
				var paused      := ProductionManager.is_paused(k)
				var user_paused := ProductionManager.is_user_paused(k)
				sl.text    = "⚡ Slowed %d%%  //  Energy Crisis" % [int((1.0 - er) * 100)]
				sl.visible = not paused and not user_paused and er < 0.999
			_refresh_bar_label_status(k)

	_refresh_district_energy_lbl()

var _active_district_energy_lbl: Label = null

## A building card's state line: what it makes, or why it's idle; dimmed when
## switched off, with the energy-crisis slowdown when it applies.
func _refresh_building_item(key: String, m: Dictionary, item: ListItem) -> void:
	var def: BuildingDef = m.get("def", null)
	if def == null:
		return
	var user_off := ProductionManager.is_user_paused(key)
	var paused := ProductionManager.is_paused(key)
	item.modulate.a = 0.55 if user_off else 1.0
	item.cycle = ProductionManager.cycle_text(ProductionManager.building_cycle_sec(def)) if _shows_building_cycle(def) else ""
	if user_off:
		item.stats = PackedStringArray()
		item.description = "Switched off  //  right-click to resume"
	elif ProductionManager.is_storage_full(key):
		item.stats = PackedStringArray()
		item.description = "Storage full"
	elif paused:
		item.stats = PackedStringArray()
		item.description = "Waiting"
	else:
		var r_pp: PlanetProgress = GameState.get_planet(m.get("planet_seed", -1))
		if r_pp == null:
			return
		var stats := _building_stats(r_pp, m.get("entry", {}), def, int(m.get("count", 1)))
		var er := ProductionManager.get_energy_ratio(m.get("planet_seed", -1))
		if not def.is_wonder and def.energy_flow() < 0.0 and er < 0.999:
			stats.append("warning:Slowed %d%%" % int((1.0 - er) * 100))
		item.stats = stats

## "+2" / "−1.5" — the energy icon stands beside it.
func _fmt_energy(val: float) -> String:
	var s := "+" if val >= 0.0 else "−"
	if absf(val - roundf(val)) > 0.01:
		return s + "%.1f" % absf(val)
	return s + "%.0f" % absf(val)

## Hover tip that waits a moment (playtest 31.10: a mouse passing over a row of
## chips must not pop a tip on each one).
const CHIP_TIP_DELAY := 0.45

func _hover_tip(c: Control, title: String, text: String) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.mouse_entered.connect(func() -> void:
		c.set_meta("tip_hover", true)
		# a weak ref, not the chip: a panel rebuild can free it before the timer
		# fires, and a lambda that holds a freed node errors when called
		var wc: WeakRef = weakref(c)
		get_tree().create_timer(CHIP_TIP_DELAY).timeout.connect(func() -> void:
			var chip := wc.get_ref() as Control
			if chip != null and chip.get_meta("tip_hover", false):
				TooltipManager.show_tip(title, text)))
	c.mouse_exited.connect(func() -> void:
		c.set_meta("tip_hover", false)
		TooltipManager.hide_tip())

func _res_title(id: String) -> String:
	if Economy.is_raw(id) or id == Economy.RAW:
		return "Raw"
	return "Housing" if id == Economy.POPULATION else Economy.display_name(id)

## One value chip explained: what it is and who makes it.
func _res_chip_tip(id: String, v: float, who: String) -> String:
	var by := (", made by %s" % who) if who != "" else ""
	match id:
		Economy.ENERGY:
			return "+%s energy%s. Energy is a standing amount, not per cycle." % [BuildingDef._num(snappedf(v, 0.1)), by]
		Economy.POPULATION:
			return "+%s housing%s. Housing raises the max population." % [Economy.fmt(v), by]
	return "+%s per cycle%s." % [Economy.fmt(v) if absf(v) >= 1000.0 else BuildingDef._num(snappedf(v, 0.1)), by]

## Workers set aside for this district's buildings still under construction
## (the panel leaves them out until the building is done, playtest 12.11).
func _constructing_workers(pp: PlanetProgress, poi: POIData) -> int:
	var n := 0
	for e: Dictionary in pp.buildings_in_district(poi.label):
		if e.get("constructing", false):
			var bdef := BuildingDef.find(e.get("building_id", ""))
			if bdef != null:
				n += bdef.pop_use() * int(e.get("amount", 1))
	return n

## A small "[icon] text" chip in a panel row (StatLabel, icon tinted).
## With `tip_title`, hovering the chip shows its own tooltip.
## `text_col` colours the number only (the icon keeps `col`), e.g. a red energy
## figure beside the yellow energy icon.
func _mini_chip(icon_id: String, text: String, col: Color, tip_title := "", tip := "",
		text_col := Color(0, 0, 0, 0)) -> HBoxContainer:
	var chip := HBoxContainer.new()
	chip.add_theme_constant_override("separation", 2)
	chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if tip_title != "":
		_hover_tip(chip, tip_title, tip)
	var ic := TextureRect.new()
	ic.texture = UIIcons.get_icon(icon_id)
	ic.self_modulate = col
	ic.custom_minimum_size = Vector2(10, 10)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(ic)
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"StatLabel"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if text_col.a > 0.0:
		l.add_theme_color_override("font_color", text_col)
	chip.add_child(l)
	return chip

## "Bonuses" row of the district panel: the geography and location bonuses the
## district already has, as chips (the tooltip lists the parts). Null when the
## district makes nothing of its own.
func _build_district_bonus_row(poi: POIData, planet: PlanetData) -> Control:
	var ddef := ProductionManager.district_def(poi)
	if ddef == null or ddef.base_outputs.is_empty():
		return null
	var row := HBoxContainer.new()
	var k := _key_label("upgrade", "Bonuses", "What this spot adds to the district's own output. Hover each for its parts.")
	k.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(k)
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 8)
	chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var good := UIStyle.color(&"good")
	var geo := 0.0
	var specialisations := {}
	if not poi.is_orbital():   # Cities take it too (playtest 07.11); the Orbit none
		for id: String in ddef.base_outputs:
			var fam := FeatureMap.family_of(id)
			var base := FeatureMap.bonus_for(poi.site_features, fam, false)
			var extra := FeatureMap.bonus_for(poi.site_features, fam) - base
			geo = maxf(geo, base)
			if extra > 0.0005 and not specialisations.has(fam):
				specialisations[fam] = {"output": id, "extra": extra}
	# geography reads as a multiplier, as everywhere else ("2x")
	var geo_lines := _family_bonus_lines(poi.site_features, ddef.base_outputs, poi.is_orbital())
	# 10.11: only the bonuses it has; an empty one ("Location —") is left out
	if geo > 0.0005:
		chips.add_child(_mini_chip("map", "Geography %s" % Economy.mult_text(1.0 + geo), good, "Geography",
			"Terrain and research contributions to the district's own output.\n\n" + "\n".join(geo_lines)))
	var loc := Location.breakdown(planet, poi)
	var lm := float(loc["mult"])
	if loc.get("nearest", null) != null:
		var near_share := Balance.cfg.neighbour_mult * SkillTree.get_proximity_mult()
		chips.add_child(_mini_chip("explore", "Location %s" % Economy.mult_text(lm), good if lm > 1.005 else Color.html(BB_DIM), "Location",
			"In the Near band, each same-kind district adds %s and each Capital District adds %s.\n\n" % [
				Economy.mult_delta_text(near_share), Economy.mult_delta_text(Balance.cfg.centre_near)]
			+ "\n".join(_location_simple_lines(loc))))
	# the City's Capital supports, the planet's (Orbit, traits) and companions:
	# applied to everything made here, so the Total shows them (playtest 07.11)
	var sup := _district_supports(poi, planet)
	if not sup.is_empty():
		var best := 0.0
		for id: String in sup:
			best = maxf(best, float(sup[id]["all"]))
		# all of it from the advisor in office: say who (playtest 12.11: "+10%
		# from where?" on the first Commercial District)
		var only_agents := true
		for id: String in sup:
			if float(sup[id]["city"]) > 0.0005 or float(sup[id]["planet"]) > 0.0005:
				only_agents = false
		var sup_name := _agents_name() if only_agents else "Supports"
		chips.add_child(_mini_chip("capital", "%s +%s%%" % [sup_name, _pct(snappedf(best, 0.01))], good,
			"Supports", _supports_tip(sup)))
	if chips.get_child_count() == 0:   # no bonus at all: no row
		row.free()
		chips.free()
		return null
	var m := MarqueeLabel.wrap(chips)
	m.align = 1.0
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(m)
	if specialisations.is_empty():
		return row

	var tip := "Adds to the geography multiplier for the district's own output.\n\n" \
		+ "\n".join(_rows_text(_geo_rows(poi.site_features, ddef.base_outputs, false, true)))
	var research_row := HBoxContainer.new()
	research_row.add_child(_key_label("upgrade", "Specialisation", tip))
	var research_chips := HBoxContainer.new()
	research_chips.add_theme_constant_override("separation", 8)
	research_chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for entry: Dictionary in specialisations.values():
		research_chips.add_child(_mini_chip(String(entry["output"]), Economy.mult_delta_text(float(entry["extra"])),
			good, "Geography Specialisation", tip))
	var research_marquee := MarqueeLabel.wrap(research_chips)
	research_marquee.align = 1.0
	research_marquee.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	research_row.add_child(research_marquee)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	box.add_child(row)
	box.add_child(research_row)
	return box

## The supports on what a district makes, per resource it makes (base and
## buildings; energy and housing left out): { id: { "city", "planet",
## "companions", "all" } as fractions }, only those above zero.
func _district_supports(poi: POIData, planet: PlanetData) -> Dictionary:
	var pp := GameState.get_planet(planet.seed)
	var ids := {}
	var ddef := ProductionManager.district_def(poi)
	if ddef != null:
		for id: String in ddef.base_outputs:
			ids[id] = true
	for id: String in _district_buildings_sums(pp, poi):
		ids[id] = true
	var out := {}
	var city := Economy.city_key(planet, poi.label)
	for id: String in ids:
		if id == Economy.ENERGY or id == Economy.POPULATION:
			continue
		var all := Economy.scope_bonus(pp, poi.label, id, planet) - 1.0
		if all < 0.0005:
			continue
		out[id] = {"city": Economy.city_support(pp, city, id, planet) - 1.0,
			"planet": Economy.planet_bonus(pp, id, planet) - 1.0,
			"companions": Excavations.global_mult(id) - 1.0,
			"trait": Economy.colony_trait_bonus(planet, poi.label, id), "all": all}
	return out

func _supports_tip(sup: Dictionary) -> String:
	var lines: Array[String] = ["Raises everything made here, district and buildings:", ""]
	for id: String in sup:
		var s: Dictionary = sup[id]
		var parts: Array[String] = []
		for k: Array in [["city", "Capital"], ["planet", "Planet"], ["companions", _agents_name()],
			["trait", Narrative.ui("colony_trait.%s.title" % GameState.colony_trait)]]:
			if float(s[k[0]]) > 0.0005:
				parts.append("%s +%s%%" % [k[1], _pct(snappedf(float(s[k[0]]), 0.01))])
		lines.append("%s  %s   %s" % [UIIcons.bb(id, 11, Economy.color_of(id)),
			_bb("+%s%%" % _pct(snappedf(float(s["all"]), 0.01)), BB_GOOD), _bb("  //  ".join(parts), BB_DIM)])
	lines.append("")
	lines.append(_bb("Capital supports come from the City's Capital District, Planet ones from the Orbit and the world's traits.", BB_DIM))
	var agents := false
	for id: String in sup:
		agents = agents or float(sup[id]["companions"]) > 0.0005
	if agents:
		lines.append(_bb("%s: the advisor you chose. Their bonus raises this everywhere; see Companions." % _agents_name(), BB_DIM))
	return "\n".join(lines)

## Who the Agents' share comes from: the advisor in office by name (else "Agents").
static func _agents_name() -> String:
	var names: Array[String] = []
	for a: String in GameState.active_agents():
		var c := CompanionDef.find(a)
		if c != null:
			names.append(c.display_name)
	return " & ".join(names) if not names.is_empty() else "Agents"

func _refresh_district_energy_lbl() -> void:
	if not is_instance_valid(_active_district_energy_lbl):
		return
	if current_data == null or _active_district_poi == null:
		return
	var pp := GameState.get_planet(current_data.seed)
	var breakdown := _planet_energy_breakdown(pp, current_data)
	var d_energy: float = breakdown.get(_active_district_poi.label, 0.0)
	_active_district_energy_lbl.text = _fmt_energy(d_energy)
	_active_district_energy_lbl.add_theme_color_override("font_color",
		UIStyle.color(&"good") if d_energy >= 0.0 else UIStyle.color(&"bad"))

func _on_building_toggled(key: String, _paused: bool) -> void:
	if not _bar_meta.has(key):
		return
	var fc: Control = _bar_meta[key].get("fill", null)
	if fc != null and is_instance_valid(fc):
		fc.queue_redraw()
	_refresh_bar_label_status(key)

func _refresh_bar_label_status(key: String) -> void:
	if not _bar_meta.has(key):
		return
	var m: Dictionary = _bar_meta[key]
	if m.get("construction", false):
		return
	var item: ListItem = m.get("item", null)
	if is_instance_valid(item):
		_refresh_building_item(key, m, item)
		for extra in m.get("also", []):
			if is_instance_valid(extra):
				_refresh_building_item(key, m, extra as ListItem)
		return
	# Spaceport stub — no live labels to refresh
	if not m.has("out_lbl"):
		return
	var out_lbl: Label = m.get("out_lbl", null)
	var def: BuildingDef = m.get("def", null)
	var fc: Color = m.get("fc", Color.WHITE)
	if is_instance_valid(out_lbl) and def != null:
		var paused := ProductionManager.is_paused(key)
		var out_text := "⏸ waiting"
		if ProductionManager.is_storage_full(key):
			out_text = "▣ storage full"
		elif not paused:
			var r_pp: PlanetProgress = GameState.get_planet(m.get("planet_seed", -1))
			if r_pp != null:
				out_text = _entry_output_text(r_pp, m.get("entry", {}), def)
		out_lbl.text = out_text
		out_lbl.add_theme_color_override("font_color",
			UIStyle.color(&"text_muted") if paused else fc)

		var slowed_lbl: Label = m.get("slowed_lbl", null)
		if is_instance_valid(slowed_lbl):
			var er := ProductionManager.get_energy_ratio(m.get("planet_seed", -1))
			slowed_lbl.text    = "⚡ Slowed %d%%  //  Energy Crisis" % [int((1.0 - er) * 100)]
			var is_user_paused := ProductionManager.is_user_paused(key)
			slowed_lbl.visible = not paused and not is_user_paused and er < 0.999

func _on_building_constructed(planet_seed: int, key: String, _building_id: String = "") -> void:
	if current_data == null or current_data.seed != planet_seed:
		return
	if ColonyTutorial.uses_start_rules() and not ColonyTutorial.active() and planet_seed == GameState.home_planet_seed:
		match _building_id:
			"survey_office", "archaeology_bureau":
				_refresh_colony_course.call_deferred()
			"government_building":
				_choose_tutorial_advisor.call_deferred()

	# Parse key format: "{seed}:{poi_label}:{idx}"
	var last_col  := key.rfind(":")
	var first_col := key.find(":")
	var poi_label     := ""
	if last_col > first_col and first_col >= 0:
		poi_label      = key.substr(first_col + 1, last_col - first_col - 1)

	# the news bar tells it ("Ribbon cut …") — never auto-select / reopen the district
	# (its sound: _on_building_constructed_sfx)

	# If a spaceport just finished construction, mark planet and refresh ships
	var pp_check := GameState.get_planet(planet_seed)
	if pp_check != null and not pp_check.has_spaceport:
		var pp_buildings: Array = pp_check.buildings
		for eb: Dictionary in pp_buildings:
			if eb.get("building_id", "") == "spaceport" and not eb.get("constructing", false):
				pp_check.has_spaceport = true
				break

	_refresh_overview_energy()

	# Keep station ship.buildings in sync when construction completes
	_sync_station_buildings()

	# Refresh panel only if the player is actively viewing that specific district.
	if _active_district_poi == null:
		return
	if poi_label != "" and _active_district_poi.label != poi_label:
		return   # completed in a different district — don’t switch view
	_build_district_panel(_active_district_poi, current_data)

func _refresh_overview_energy() -> void:
	if not is_instance_valid(_overview_energy_val) or current_data == null:
		return
	var pp := GameState.get_planet(current_data.seed)
	if pp == null:
		return
	var e_breakdown := _planet_energy_breakdown(pp, current_data)
	var bal: float   = e_breakdown.get("total", 0.0)
	var sgn := "+" if bal >= 0.0 else ""
	_overview_energy_val.text = sgn + "%.0f ⚡" % bal
	_overview_energy_val.add_theme_color_override("font_color",
		UIStyle.color(&"neutral_stroke") if bal >= 0.0 else UIStyle.color(&"bad"))

## Starts a rocket launch animation. Multiple can run concurrently.
## An Orbit district takes this × its DistrictDef.construction_duration — close
## to a surface district, a little longer for the flight.
const ORBIT_BUILD_TIME_MULT := 1.25
## Share of an Orbit district's build time the rocket's flight takes; the
## deployment in orbit takes the rest.
const ORBIT_LAUNCH_SHARE := 0.85

func _play_rocket_animation(planet_seed: int, poi: POIData, on_complete: Callable,
		sp_pm_key: String = "", ship_name: String = "Pioneer", ship_type: String = "shuttle",
		ship_cargo: Dictionary = {}, destination_ship_id: String = "",
		transfer_dir: String = "", transfer_resource: String = "", transfer_amount: int = 0,
		auto_land: bool = false, mission_tasks: Array = [],
		station_district_poi: POIData = null) -> void:
	var container: Control = planet_renderer.get_parent()
	var planet_r:  float   = planet_renderer._planet_radius_px
	const BASE_LAUNCH_DUR:  float = 22.0   # seconds at reference planet radius
	const REF_RADIUS:       float = 200.0
	const LAUNCH_TIME_SCALE: float = 1.0   # hook here for upgrade (lower = faster)
	# zoom-independent: the globe's on-screen size grows with zoom, the flight doesn't
	var launch_dur: float = (planet_r / maxf(_zoom, 0.01) / REF_RADIUS) * BASE_LAUNCH_DUR * LAUNCH_TIME_SCALE

	# An Orbit district's flight follows its construction progress instead of a
	# clock: it takes ORBIT_LAUNCH_SHARE of the build at the current build speed
	if station_district_poi != null:
		launch_dur = station_district_poi.construct_duration * ORBIT_LAUNCH_SHARE \
			/ maxf(ProductionManager.district_build_speed(), 0.01)

	# Planet center — same reference as POILayer (_planet.global_position + size*0.5)
	var planet_center_global: Vector2 = planet_renderer.global_position + planet_renderer.size * 0.5
	var center_local:         Vector2 = planet_center_global - container.get_global_rect().position

	# POI lon/lat for positioning (POILayer formula: x=sin(lon-rot)*cos(lat), y=-sin(lat))
	var poi_lon:   float = 0.0
	var poi_lat:   float = 0.0
	var start_r:   float = planet_r
	if poi != null and poi_layer != null and is_instance_valid(poi_layer):
		var ll: Vector2 = poi_layer.get_poi_lon_lat(poi.label)
		poi_lon = ll.x
		poi_lat = ll.y
		var p: Dictionary = poi_layer._get_planet_params()
		if not p.is_empty():
			start_r = p.get("r_px", planet_r)

	# Orbit insertion point: random by default, intercepted to destination if set.
	var sweep_target: float = randf_range(PI * 0.15, PI * 0.75) * (1.0 if randf() > 0.5 else -1.0)
	var sweep_sign:   float = sign(sweep_target)
	var lat_target:   float = randf_range(-PI * 0.35, PI * 0.35)

	# Predictive intercept — aim for where the station will be when we arrive.
	if destination_ship_id != "":
		var dest: ShipData = null
		for s: ShipData in ShipManager.ships_for(planet_seed):
			if s.ship_id == destination_ship_id:
				dest = s; break
		if dest != null:
			var rot_at_launch: float = planet_renderer.get_rotation_offset()
			var pred_a: float = dest.orbit_angle + dest.orbit_speed * launch_dur
			var inc: float    = dest.orbit_inclination
			var rot: float    = rot_at_launch + dest.orbit_node
			# Project predicted station position (unit-radius normalized)
			var px: float = cos(pred_a)
			var py: float = sin(pred_a) * sin(inc)
			var pz: float = sin(pred_a) * cos(inc)
			var nx: float = px * cos(rot) + pz * sin(rot)
			var ny: float = py
			# Reverse the launch math:  ty = -sin(lat_final), tx = sin(lon_final)*cos(lat_final)
			lat_target   = -asin(clampf(ny, -1.0, 1.0))
			var cos_lat: float = cos(lat_target)
			if abs(cos_lat) > 0.01:
				var sin_lon: float = clampf(nx / cos_lat, -1.0, 1.0)
				var lon1: float = asin(sin_lon)
				var lon2: float = PI - lon1
				var sw1: float  = wrapf(lon1 - poi_lon + rot_at_launch, -PI, PI)
				var sw2: float  = wrapf(lon2 - poi_lon + rot_at_launch, -PI, PI)
				sweep_target = sw1 if absf(sw1) < absf(sw2) else sw2
				sweep_sign   = sign(sweep_target)
			print("[INTERCEPT] pred_a=%.2f° target sweep=%.1f° lat=%.1f°" % [
				rad_to_deg(pred_a), rad_to_deg(sweep_target), rad_to_deg(lat_target)])

	# ── Rocket node ──────────────────────────────────────────────────────────────
	var rocket := Control.new()
	rocket.mouse_filter = Control.MOUSE_FILTER_STOP
	rocket.z_index      = 12
	rocket.custom_minimum_size = Vector2(16, 16)
	container.add_child(rocket)

	# Set initial position directly from POI screen pos — no formula conversion needed
	if poi != null and poi_layer != null and is_instance_valid(poi_layer):
		var poi_global: Vector2 = poi_layer.get_poi_screen_pos(poi.label)
		if poi_global != Vector2.ZERO:
			rocket.position = poi_global - container.get_global_rect().position

	# anim_d will be set after dict creation below; use Array wrapper for closure capture
	var anim_ref: Array[Dictionary] = []
	rocket.draw.connect(func() -> void:
		if anim_ref.is_empty():
			return
		var ad: Dictionary = anim_ref[0]
		var flame_a:      float = ad.get("flame_alpha", 1.0)
		var boosters_gone: bool = ad.get("boosters_spawned", false)
		var travel: Vector2 = ad.get("travel_dir", Vector2.UP)
		var exhaust_dir: Vector2 = -travel
		if flame_a > 0.01 and not boosters_gone:
			var e := exhaust_dir
			var b1 := (e * 4.0).floor()
			var b2 := (e * 7.0).floor()
			var b3 := (e * 10.0).floor()
			var hue: float = 0.45 + randf() * 0.25
			rocket.draw_rect(Rect2(b1, Vector2(2, 2)), Color(1.0, hue, 0.05, flame_a * 0.95))
			rocket.draw_rect(Rect2(b2, Vector2(2, 2)), Color(1.0, hue * 0.6, 0.02, flame_a * 0.55))
			rocket.draw_rect(Rect2(b3, Vector2(1, 1)), Color(1.0, 0.3, 0.0,  flame_a * 0.25))
		var col  := Color(1, 1, 1, 0.95)
		var p    := Vector2.ZERO
		var stype: String = ad.get("ship_type", "shuttle")
		if stype == "station":
			# Station: 3×3 core + solar panel wings (hidden until boosters gone)
			var core_col   := Color(0.85, 0.90, 1.0, 0.95)
			var panel_col  := Color(0.30, 0.60, 1.0, 0.90)
			rocket.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(6, 6)), core_col)
			if boosters_gone:
				# Solar panels extend once boosters are dropped
				rocket.draw_rect(Rect2(p + Vector2(-8, 0), Vector2(6, 2)), panel_col)
				rocket.draw_rect(Rect2(p + Vector2( 4, 0), Vector2(6, 2)), panel_col)
		else:
			# Shuttle: slightly larger cross sprite
			if boosters_gone:
				rocket.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p + Vector2( 2, -2), Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p,                   Vector2(2, 2)), col)
			else:
				rocket.draw_rect(Rect2(p,                   Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p + Vector2(-2,  0), Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p + Vector2( 2,  0), Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p + Vector2( 0, -2), Vector2(2, 2)), col)
				rocket.draw_rect(Rect2(p + Vector2( 0,  2), Vector2(2, 2)), col)
				# Extra pixel to make it feel slightly bigger than before
				rocket.draw_rect(Rect2(p + Vector2(-2, -2), Vector2(2, 2)), Color(col, 0.55))
				rocket.draw_rect(Rect2(p + Vector2( 2, -2), Vector2(2, 2)), Color(col, 0.55)))

	var lbl := Label.new()
	var eta_secs: int = int(ceil(launch_dur))
	@warning_ignore("integer_division")
	lbl.text = "eta %02d:%02d" % [eta_secs / 60, eta_secs % 60]
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply_orbitron(lbl, 7)
	lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.80))
	lbl.position = Vector2(6, -5)
	rocket.add_child(lbl)

	var anim_d: Dictionary = {
		"rocket":          rocket,
		"container":       container,
		"center_local":    center_local,
		"planet_r_frac":   start_r / maxf(planet_r, 1.0),
		"anim_r":          start_r,
		"poi_lon":      poi_lon,
		"poi_lat":      poi_lat,
		"lon_sweep":    0.0,
		"lat_sweep":    0.0,
		"sweep_target": sweep_target,
		"lat_target":   lat_target,
		"sweep_sign":   sweep_sign,
		"flame_alpha":     1.0,
		"phase":           0,
		"phase_t":         0.0,
		"planet_seed":     planet_seed,
		"launch_dur":      launch_dur,
		"eta_lbl":         lbl,
		"hover_active":    false,
		"on_complete":     on_complete,
		"sp_pm_key":       sp_pm_key,
		"ship_name":            ship_name,
		"ship_type":            ship_type,
		"ship_cargo":           ship_cargo,
		"destination_ship_id":  destination_ship_id,
		"transfer_dir":         transfer_dir,
		"transfer_resource":    transfer_resource,
		"transfer_amount":      transfer_amount,
		"auto_land":            auto_land,
		"mission_tasks":        mission_tasks,
		"station_district_poi": station_district_poi,
	}
	anim_ref.append(anim_d)
	_rocket_anims.append(anim_d)
	AudioManager.play("rocket", -4.0)
	_auto_follow_launch(anim_d, ship_type)

	# Make rocket clickable — show a lightweight launch info panel
	rocket.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	rocket.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	rocket.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed \
				and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			_show_launch_info_panel(anim_ref[0], container))

## Launch / deploy animations project with the tilt: the globe stays free to tilt.
const TILT_FOLLOWS_LAUNCHES := true
## A launch older than this no longer holds the camera tilt.
const TILT_LOCK_MAX_SEC := 45.0

func _tilt_lock_needed() -> bool:
	# launches and deploys now project with the camera tilt — nothing to lock
	if TILT_FOLLOWS_LAUNCHES:
		return false
	for d: Dictionary in _rocket_anims:
		if float(d.get("_age", 0.0)) < TILT_LOCK_MAX_SEC and is_instance_valid(d.get("rocket", null)) \
				and (d["rocket"] as Control).visible:
			return true
	for da: Dictionary in _deploy_anims:
		if float(da.get("t", 0.0)) < float(da.get("duration", 0.0)) and is_instance_valid(da.get("ctrl", null)):
			return true
	return false

## Called every _process frame while any rocket animations are active.
func _tick_rocket_anim(delta: float) -> void:
	var done: Array[Dictionary] = []
	for d: Dictionary in _rocket_anims:
		d["_age"] = float(d.get("_age", 0.0)) + delta
		if not is_instance_valid(d.get("rocket")):
			done.append(d)
			continue
		_tick_one_rocket(d, delta)
		if d.get("_finished", false):
			done.append(d)
	for d: Dictionary in done:
		_rocket_anims.erase(d)

func _tick_one_rocket(d: Dictionary, delta: float) -> void:
	if not is_instance_valid(d.get("rocket")):
		return
	var rocket: Control = d["rocket"]

	var phase: int   = d["phase"]
	var t:     float = d["phase_t"]

	# Planet radius fresh each tick (handles window resize)
	var planet_r: float = planet_renderer._planet_radius_px
	var orbit_r:  float = planet_r * 1.06
	var start_r:  float = d["planet_r_frac"] * planet_r

	# Two sub-phases within phase 0, each 0→1:
	# Sub-phase A (t < 0.5): radial rise using POILayer formula (starts at exact district pos)
	# Sub-phase B (t ≥ 0.5): circularise — lerp from rise-end to orbital insert point
	# Both endpoints re-computed each tick so planet drag rotates everything correctly.

	var LAUNCH_DUR: float = d["launch_dur"]

	# Speed profile: sin curve — accelerates to peak at t=0.5, then decelerates to 0.
	# lon_sweep uses integral of sin: 0.5*(1-cos(t*PI)) → smooth S from 0 to sweep_target.
	# radius uses same curve (ease in+out together).
	var finished := false
	match phase:
		0:
			var _st_poi: POIData = d.get("station_district_poi", null)
			if _st_poi != null:
				# an Orbit district: the flight is its construction progress
				# (ProductionManager), so it speeds up with the build
				t = 1.0 if not _st_poi.constructing \
					else clampf(_st_poi.construct_progress / ORBIT_LAUNCH_SHARE, 0.0, 1.0)
			else:
				t += delta / LAUNCH_DUR
			if t >= 1.0:
				t = 1.0
				finished = true
			d["phase_t"] = t
			var _eta_sec: int = int(ceil((1.0 - t) * LAUNCH_DUR))
			if _st_poi != null and _st_poi.constructing:
				_eta_sec = int(ceil((1.0 - _st_poi.construct_progress) * _st_poi.construct_duration \
					/ maxf(ProductionManager.district_build_speed(), 0.01)))
			if is_instance_valid(d.get("eta_lbl")):
				@warning_ignore("integer_division")
				(d["eta_lbl"] as Label).text = "eta %02d:%02d" % [_eta_sec / 60, _eta_sec % 60]

			# Speed profile: ease-in [0→0.5], then linear decel to CRUISE_FRAC of peak [0.5→1].
			# Normalized so curve reaches exactly 1.0 at t=1 (no stopping short).
			# CRUISE_FRAC = velocity at orbit entry as fraction of peak.
			const CRUISE_FRAC: float = 0.10
			const D: float = (1.0 + CRUISE_FRAC) * 0.5
			var curve: float
			if t <= 0.5:
				# Quadratic ease-in: slow initial ramp, constant acceleration feel.
				# Lower initial jerk than sine (28% of sine's initial acceleration).
				curve = 2.0 * t * t
			else:
				var u: float     = (t - 0.5) / 0.5
				var integ: float = u - u * u * (1.0 - CRUISE_FRAC) * 0.5
				curve = 0.5 + (integ / D) * 0.5
			d["anim_r"]      = lerpf(start_r, orbit_r, curve)
			d["lon_sweep"]   = d["sweep_target"] * curve
			d["lat_sweep"]   = (d["lat_target"] - d["poi_lat"]) * curve
			d["flame_alpha"] = clampf(1.0 - t / 0.5, 0.0, 1.0) if t < 0.5 else 0.0

			# Booster separation particles at peak speed (t crosses 0.5)
			if not d.get("boosters_spawned", false) and t >= 0.5:
				d["boosters_spawned"] = true
				var lon_deg_bp := rad_to_deg(d["poi_lon"] + d["lon_sweep"])
				var lat_deg_bp := rad_to_deg(d["poi_lat"] + d["lat_sweep"])
				poi_layer.spawn_floating_text(lon_deg_bp, lat_deg_bp, "Booster dropped!", Color(0.95, 0.45, 0.15), 11)
				
				d["booster_particles"] = []
				var rot_bp:  float   = planet_renderer.get_rotation_offset()
				var lon_bp:  float   = d["poi_lon"] + d["lon_sweep"] - rot_bp
				var lat_bp:  float   = d["poi_lat"] + d["lat_sweep"]
				# abs_lon = planet-fixed longitude (no rot offset), so particle co-rotates with planet.
				var abs_lon_bp: float = d["poi_lon"] + d["lon_sweep"]
				var r_bp:       float = d["anim_r"]
				var vel_dir: Vector2 = Vector2(
					cos(lon_bp)*cos(lat_bp)*d["sweep_target"],
					-cos(lat_bp)*(d["lat_target"]-d["poi_lat"])
				).normalized()
				var perp: Vector2 = Vector2(-vel_dir.y, vel_dir.x)
				var is_station: bool = d.get("ship_type", "shuttle") == "station"
				var booster_signs: Array = [1.0, -1.0, 0.0, 0.3] if is_station else [1.0, -1.0]
				for sp: float in booster_signs:
					# Backward + lateral spread so both boosters separate visibly
					var vel_px: Vector2 = (-vel_dir * 0.7 + perp * sp * 0.7).normalized() * 10.0
					var bp_angle: float = atan2(-vel_dir.y, -vel_dir.x)
					var bp_data: Dictionary = {
						"abs_lon": abs_lon_bp,
						"lat":     lat_bp,
						"vel_lon": vel_px.x / r_bp,
						"vel_lat": -vel_px.y / r_bp,
						"r":       r_bp,
						"angle":   bp_angle,
						"alpha":   1.0
					}
					var bp_node := Control.new()
					bp_node.mouse_filter = Control.MOUSE_FILTER_IGNORE
					bp_node.z_index = 11
					bp_node.size    = Vector2(4, 4)
					d["container"].add_child(bp_node)
					bp_data["node"] = bp_node
					var bp_ref: Dictionary = bp_data
					bp_node.draw.connect(func() -> void:
						if bp_ref["alpha"] > 0.0:
							var a: float = bp_ref["angle"]
							bp_node.draw_set_transform(Vector2.ZERO, a, Vector2.ONE)
							bp_node.draw_rect(Rect2(Vector2(-3, -1), Vector2(6, 2)),
								Color(1.0, 1.0, 1.0, bp_ref["alpha"]))
							bp_node.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE))
					d["booster_particles"].append(bp_data)

	# ── Tick booster particles ────────────────────────────────────────────────────
	if d.get("booster_particles") != null:
		var alive: Array = []
		var bp_center: Vector2 = planet_renderer.global_position + planet_renderer.size * 0.5 \
			- d["container"].get_global_rect().position
		var decay: float = pow(0.85, delta * 60.0)
		for bp: Dictionary in d["booster_particles"]:
			bp["abs_lon"] += bp["vel_lon"] * delta
			bp["lat"]     += bp["vel_lat"] * delta
			bp["vel_lon"] *= decay
			bp["vel_lat"] *= decay
			bp["alpha"]   -= delta * 0.55
			if bp["alpha"] > 0.0:
				var bv: Vector3 = planet_renderer.lonlat_to_view(bp["abs_lon"], bp["lat"])
				var r_bp:       float = bp["r"]
				if bp.get("node") != null and is_instance_valid(bp["node"]):
					bp["node"].position = bp_center + Vector2(bv.x, bv.y) * r_bp
					bp["node"].queue_redraw()
				alive.append(bp)
			else:
				if bp.get("node") != null and is_instance_valid(bp["node"]):
					bp["node"].queue_free()
		d["booster_particles"] = alive

	# Same projection as POILayer (spin and camera tilt), so the rocket stays on
	# its pad and its path while the globe is turned or tilted
	var lat:     float   = d["poi_lat"] + d["lat_sweep"]
	var r:       float   = d["anim_r"]
	var view:    Vector3 = planet_renderer.lonlat_to_view(d["poi_lon"] + d["lon_sweep"], lat)
	# its last two surface points: the lander's orbit carries on from them
	var abs_now := Vector2(float(d["poi_lon"]) + float(d["lon_sweep"]), lat)
	if d.has("last_abs") and (d["last_abs"] as Vector2).distance_to(abs_now) > 1e-5:
		d["prev_abs"] = d["last_abs"]
	d["last_abs"] = abs_now
	# Re-derive center each frame so it stays in sync with OrbitalLayer._planet_center.
	var center:  Vector2 = planet_renderer.global_position + planet_renderer.size * 0.5 \
		- d["container"].get_global_rect().position
	d["center_local"] = center
	var offset:  Vector2 = Vector2(view.x, view.y) * r
	var prev_rpos: Vector2 = d.get("prev_rocket_pos", center + offset)
	rocket.position = center + offset
	# Travel direction: from previous position to current (velocity vector)
	var travel_delta: Vector2 = rocket.position - prev_rpos
	if travel_delta.length() > 0.1:
		d["travel_dir"] = travel_delta.normalized()
	d["prev_rocket_pos"] = rocket.position

	# ── Occlusion: hide when behind planet ────────────────────────────────────────
	var depth: float = view.z
	rocket.visible = not (depth < -0.05 and offset.length() < planet_r * 0.99)
	# launched from another body (the view switched to the Moon): keep flying, unseen
	if current_data == null or current_data.seed != int(d["planet_seed"]):
		rocket.visible = false
		if d.get("booster_particles") != null:
			for bp: Dictionary in d["booster_particles"]:
				bp["alpha"] = 0.0

	rocket.queue_redraw()

	# ── Hover tooltip ────────────────────────────────────────────────────────────
	var ctr2: Control = d["container"]
	var mp:   Vector2 = get_viewport().get_mouse_position()
	var rp:   Vector2 = ctr2.get_global_rect().position + rocket.position
	var near: bool    = not CursorManager.keys_mode and rocket.visible and mp.distance_to(rp) < 12.0
	if near and not d["hover_active"]:
		d["hover_active"] = true
		CursorManager.set_state(CursorManager.State.POINTER)
		if String(d.get("ship_type", "")) == "lander":
			TooltipManager.show_tip("Colony Lander", "Lifting off from the Spaceport\nDouble-click to follow it")
		else:
			TooltipManager.show_tip("Shuttle", "Launching to orbit")
	elif not near and d["hover_active"]:
		d["hover_active"] = false
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip()

	if finished:
		_finish_rocket_anim(d)
		return

## Same projection formula as OrbitalLayer._project, returns 2D screen offset from center.
func _orbital_project_2d(angle: float, inc: float, r: float, rot: float) -> Vector2:
	var px: float = r * cos(angle)
	var py: float = r * sin(angle) * sin(inc)
	var pz: float = r * sin(angle) * cos(inc)
	var rx: float = px * cos(rot) + pz * sin(rot)
	return Vector2(rx, py)

## Finds the orbit_angle whose screen projection is closest to the given offset.
## Numerical search: 720 coarse samples + 100 fine refinement steps.
func _find_orbit_angle_for_pos(target: Vector2, inc: float, r: float, rot: float) -> float:
	const COARSE: int = 720
	var best_a: float = 0.0
	var best_d: float = INF
	for i in COARSE:
		var a: float   = i * TAU / COARSE
		var d: float   = (_orbital_project_2d(a, inc, r, rot) - target).length_squared()
		if d < best_d:
			best_d = d
			best_a = a
	# Refine around best_a
	var step: float = TAU / COARSE
	for i in 100:
		var a: float = best_a + (i - 50) * step * 0.02
		var d: float = (_orbital_project_2d(a, inc, r, rot) - target).length_squared()
		if d < best_d:
			best_d = d
			best_a = a
	return best_a

## Called when fade phase ends — spawns ship and clears animation state.
func _finish_rocket_anim(d: Dictionary) -> void:
	var rocket: Control = d["rocket"] if is_instance_valid(d.get("rocket")) else null

	if rocket != null and is_instance_valid(rocket):
		rocket.queue_free()
	TooltipManager.hide_tip()
	CursorManager.set_state(CursorManager.State.NORMAL)

	var rot_now: float = planet_renderer.get_rotation_offset()
	var orbit_r: float = planet_renderer._planet_radius_px * 1.06

	# Compute insertion point analytically at t=1 — avoids reading rocket.position
	# from the previous frame (t<1) which caused a visible teleport on spawn.
	var lon_final: float = d["poi_lon"] + d["sweep_target"] - rot_now
	var lat_final: float = d["lat_target"]
	
	var lon_deg := rad_to_deg(d["poi_lon"] + d["sweep_target"])
	var lat_deg := rad_to_deg(lat_final)
	if d.get("destination_ship_id", "") == "":
		poi_layer.spawn_floating_text(lon_deg, lat_deg, "Orbit reached!", Color(0.15, 0.95, 0.45), 11)
	var tx: float = sin(lon_final) * cos(lat_final)   # normalised
	var ty: float = -sin(lat_final)

	# Analytical 3-DOF solution: orbit_angle + orbit_inc + orbit_node
	# gives EXACT position AND correct tangent direction simultaneously.
	#
	# Fix a = ±π/2 (tangent is purely horizontal at these points):
	#   a = -π/2 → tangent = (+cos(R), 0), matches sweep going right
	#   a = +π/2 → tangent = (-cos(R), 0), matches sweep going left
	# where R = rot_now + node.
	#
	# Then solve inc and node from position equations at the chosen a.

	# a = ±π/2 → tangent is purely horizontal, matches rocket's sweep direction.
	# a = -π/2: tangent = (+cos(R), 0) → sweep right
	# a = +π/2: tangent = (-cos(R), 0) → sweep left
	var orbit_angle: float
	var orbit_inc:   float
	var orbit_node:  float

	# Full 3-DOF insertion that places the ship EXACTLY at the rocket's screen endpoint:
	#
	#   orbit_angle a = atan2(-ty, tx)
	#   orbit_inc  i  such that sin(a)*sin(i) = ty  →  i = arcsin(ty/sin(a))
	#   orbit_node n  such that cos(a)*cos(rot)+ty*sin(rot) = tx  →  solve for rot = rot_now+n
	#
	# _project uses rot = _planet_rotation + orbit_node, so at spawn (planet_rotation=rot_now)
	# we need rot_eff = rot_now + orbit_node → orbit_node = rot_eff - rot_now.
	orbit_angle = atan2(-ty, tx)

	var sin_a: float = sin(orbit_angle)
	if abs(sin_a) > 0.001:
		orbit_inc = asin(clampf(ty / sin_a, -1.0, 1.0))
	else:
		orbit_inc = 0.0

	# Solve: cos(a)*cos(rot) + sin(a)*cos(inc)*sin(rot) = tx
	# Two solutions exist; pick the one where rz < 0 (ship on front/visible side of planet).
	# rz = -cos(a)*sin(rot) + sin(a)*cos(inc)*cos(rot)
	var ca: float  = cos(orbit_angle)
	var sc: float  = sin(orbit_angle) * cos(orbit_inc)
	var mag: float = sqrt(ca * ca + sc * sc)
	if mag > 0.001:
		var phi: float  = atan2(sc, ca)
		var arc: float  = acos(clampf(tx / mag, -1.0, 1.0))
		var re1: float  = rot_now + wrapf(phi + arc - rot_now, -PI, PI)
		var re2: float  = rot_now + wrapf(phi - arc - rot_now, -PI, PI)
		var rz1: float  = -ca * sin(re1) + sc * cos(re1)
		var rz2: float  = -ca * sin(re2) + sc * cos(re2)
		# Prefer the solution that puts ship on front side (rz < 0)
		var use_re: float
		if rz1 < 0.0 and rz2 >= 0.0:
			use_re = re1
		elif rz2 < 0.0 and rz1 >= 0.0:
			use_re = re2
		else:
			# Both same side — pick smallest orbit_node deviation
			var n1: float = wrapf(re1 - rot_now, -PI, PI)
			var n2: float = wrapf(re2 - rot_now, -PI, PI)
			use_re = re1 if absf(n1) < absf(n2) else re2
		orbit_node = wrapf(use_re - rot_now, -PI, PI)
	else:
		orbit_node = 0.0

	var rdx_raw: float   = d["sweep_sign"] * cos(lat_final)
	var eff_rot2: float  = rot_now + orbit_node
	var p1: Vector2      = _orbital_project_2d(orbit_angle,         orbit_inc, orbit_r, eff_rot2)
	var p2: Vector2      = _orbital_project_2d(orbit_angle + 0.002, orbit_inc, orbit_r, eff_rot2)
	var speed_sign: float = 1.0 if (p2 - p1).x * rdx_raw >= 0.0 else -1.0
	const _CF: float = 0.10
	const _D:  float = (1.0 + _CF) * 0.5
	var _LD: float = d["launch_dur"]
	var exit_rate: float = (_CF / _D) * (2.0 / _LD)

	var st_poi: POIData = d.get("station_district_poi", null)
	if st_poi != null:
		# Orbital district — update POI with analytically computed orbit params
		st_poi.orbit_angle       = orbit_angle
		st_poi.orbit_inclination = orbit_inc
		st_poi.orbit_node        = orbit_node
		st_poi.orbit_speed       = speed_sign * exit_rate
		st_poi.orbit_radius      = 1.06
		if _orbital_layer != null and is_instance_valid(_orbital_layer):
			_spawn_station_deploy_poi(st_poi, d["container"], d["on_complete"])
			_orbital_layer.queue_redraw()
		d["_finished"] = true
		return  # on_complete called by _spawn_station_deploy_poi when anim ends
	else:
		var ship := ShipManager.launch(d["planet_seed"], d.get("ship_name", "Pioneer"))
		ship.ship_type         = d.get("ship_type", "shuttle")
		ship.cargo             = d.get("ship_cargo", {})
		ship.orbit_angle       = orbit_angle
		ship.orbit_inclination = orbit_inc
		ship.orbit_node        = orbit_node
		ship.orbit_speed       = speed_sign * exit_rate
		if ship.ship_type == "lander":
			_fit_lander_orbit(ship, d)
		if _orbital_layer != null and is_instance_valid(_orbital_layer):
			_orbital_layer.queue_redraw()
		var tasks: Array = d.get("mission_tasks", [])
		ship.mission_tasks      = tasks.duplicate(true)
		ship.mission_task_index = 0
		var _skip_types: Array = ["move_orbit", "pick_planet"]
		while ship.mission_task_index < ship.mission_tasks.size() \
				and _skip_types.has((ship.mission_tasks[ship.mission_task_index] as Dictionary).get("type", "")):
			ship.mission_task_index += 1
		_advance_mission(ship)
		if ship.ship_type == "station" and _orbital_layer != null:
			_spawn_station_deploy(ship, d["container"])

	var cb: Callable = d["on_complete"]
	d["_finished"] = true
	cb.call()

# ── Station deploy animation ──────────────────────────────────────────────────

## Spawns a short solar-panel deploy animation at the ship's initial orbit position.
func _spawn_station_deploy(ship: ShipData, container: Control) -> void:
	if _orbital_layer == null or not is_instance_valid(_orbital_layer):
		return
	var ctrl := Control.new()
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl.z_index = 10
	container.add_child(ctrl)
	var da: Dictionary = {
		"ship":     ship,
		"ctrl":     ctrl,
		"t":        0.0,
		"duration": 2.2,
	}
	ctrl.draw.connect(func() -> void:
		var sv2 := _orbital_layer._project(ship, ship.orbit_angle)
		if _orbital_layer._is_occluded(sv2):
			return
		var origin: Vector2 = _orbital_layer._planet_center + Vector2(sv2.x, sv2.y)
		var p2 := ctrl.get_global_transform().affine_inverse() * origin
		var t2: float = da.get("t", 0.0)
		var progress: float = clampf(t2 / da["duration"], 0.0, 1.0)
		var ease_p: float   = ease(progress, -2.0)  # ease-out
		var alpha: float    = 1.0 - clampf((progress - 0.7) / 0.3, 0.0, 1.0)

		# Core remains visible throughout
		var core_col := Color(0.85, 0.90, 1.0, alpha)
		ctrl.draw_rect(Rect2(p2 + Vector2(-2,-2), Vector2(6,6)), core_col)

		# Panels extend outward as progress increases
		var panel_ext: float = ease_p * 10.0
		var panel_col2 := Color(0.30, 0.60, 1.0, alpha * 0.85)
		if panel_ext > 1.0:
			ctrl.draw_rect(Rect2(p2 + Vector2(-4.0 - panel_ext, 0), Vector2(panel_ext, 2)), panel_col2)
			ctrl.draw_rect(Rect2(p2 + Vector2( 4.0,             0), Vector2(panel_ext, 2)), panel_col2)

		# Deploy sparks: 4 pixels scatter outward then fade
		if progress < 0.5:
			var spark_alpha: float = 1.0 - (progress / 0.5)
			var spark_col := Color(0.70, 0.88, 1.0, spark_alpha * alpha)
			var spread: float = ease_p * 14.0
			for i in 4:
				var angle: float = (i / 4.0) * TAU + progress * PI
				var sp: Vector2  = p2 + Vector2(cos(angle), sin(angle)) * spread
				ctrl.draw_rect(Rect2(sp, Vector2(2, 2)), spark_col)
		)

	_deploy_anims.append(da)

func _spawn_station_deploy_poi(poi: POIData, container: Control, on_complete: Callable = Callable()) -> void:
	if _orbital_layer == null or not is_instance_valid(_orbital_layer):
		if on_complete.is_valid(): on_complete.call()
		return
	var ctrl := Control.new()
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl.z_index = 10
	container.add_child(ctrl)
	var da: Dictionary = {
		"poi":          poi,
		"ctrl":         ctrl,
		"t":            0.0,
		"duration":     2.2,
		"launch_frac":  ORBIT_LAUNCH_SHARE,
		"on_complete":  on_complete,
	}
	ctrl.draw.connect(func() -> void:
		var sv2 := _orbital_layer._project_poi(poi, poi.orbit_angle)
		if _orbital_layer._is_occluded_r(sv2):
			return
		var origin_local: Vector2 = _orbital_layer._planet_center + Vector2(sv2.x, sv2.y)
		var origin_global: Vector2 = _orbital_layer.get_global_transform() * origin_local
		var p2 := ctrl.get_global_transform().affine_inverse() * origin_global
		var t2: float = da.get("t", 0.0)
		var progress: float = clampf(t2 / da["duration"], 0.0, 1.0)
		var ease_p: float   = ease(progress, -2.0)
		var alpha: float    = 1.0 - clampf((progress - 0.7) / 0.3, 0.0, 1.0)
		var core_col := Color(0.85, 0.90, 1.0, alpha)
		ctrl.draw_rect(Rect2(p2 + Vector2(-2,-2), Vector2(6,6)), core_col)
		var panel_ext: float = ease_p * 10.0
		var panel_col2 := Color(0.30, 0.60, 1.0, alpha * 0.85)
		if panel_ext > 1.0:
			ctrl.draw_rect(Rect2(p2 + Vector2(-4.0 - panel_ext, 0), Vector2(panel_ext, 2)), panel_col2)
			ctrl.draw_rect(Rect2(p2 + Vector2( 4.0,             0), Vector2(panel_ext, 2)), panel_col2)
		if progress < 0.5:
			var spark_alpha: float = 1.0 - (progress / 0.5)
			var spark_col := Color(0.70, 0.88, 1.0, spark_alpha * alpha)
			var spread: float = ease_p * 14.0
			for i in 4:
				var angle: float = (i / 4.0) * TAU + progress * PI
				var sp: Vector2  = p2 + Vector2(cos(angle), sin(angle)) * spread
				ctrl.draw_rect(Rect2(sp, Vector2(2, 2)), spark_col)
		)
	_deploy_anims.append(da)

func _tick_deploy_anims(delta: float) -> void:
	var done: Array[Dictionary] = []
	for da: Dictionary in _deploy_anims:
		if not is_instance_valid(da.get("ctrl")):
			done.append(da)
			continue
		var ctrl2: Control = da["ctrl"]
		# The deployment follows the district's construction (launch_frac → 1.0,
		# ProductionManager): it ends when the district is built
		var dp_poi: POIData = da.get("poi", null)
		if dp_poi != null:
			var _lf: float = da.get("launch_frac", ORBIT_LAUNCH_SHARE)
			var share: float = 1.0 if not dp_poi.constructing \
				else clampf((dp_poi.construct_progress - _lf) / maxf(1.0 - _lf, 0.001), 0.0, 1.0)
			da["t"] = share * float(da["duration"])
		else:
			da["t"] = da["t"] + delta
		if da["t"] >= da["duration"]:
			ctrl2.queue_free()
			done.append(da)
			var cb: Callable = da.get("on_complete", Callable())
			if cb.is_valid(): cb.call()
		else:
			ctrl2.queue_redraw()
	for da: Dictionary in done:
		_deploy_anims.erase(da)

## Card look from the theme (ItemPanel/panel), as an editable copy.
func _card_panel_style() -> StyleBoxFlat:
	return UIStyle.box(&"ItemPanel").duplicate() as StyleBoxFlat

const WONDER_CARD_HEIGHT_MULT := 1.5

## Orb-of-Creation style: card whose background fills left→right as production ticks.
## count = number of this building type in this POI (for ×N badge)
## poi/planet/pp needed for "+" stacking button
func _build_construction_bar(def: BuildingDef, pm_key: String, entry: Dictionary = {}) -> Control:
	# ListItem look (scenes/ui/components/ListItem.tscn); its background fill is the build progress
	var card := ListItem.create(def.localized_name().to_upper(), _building_icon(def), "", [], "Constructing...  0%")
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if def.is_wonder:
		card.custom_minimum_size.y *= WONDER_CARD_HEIGHT_MULT
	card.clickable = false
	card.icon_color = UIStyle.color(&"neutral_stroke")
	card.progress_color = UIStyle.color(&"neutral_stroke")
	card.progress_striped = true
	card.progress = ProductionManager.get_construct_progress(pm_key)
	_bar_meta[pm_key] = {"item": card, "construction": true}
	# ✖ calls the building off with a full refund
	if entry.is_empty() or GameState.showcase_mode:
		return card
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(card)
	var x_btn := IconButton.create("", "cancel", IconButton.Variant.NEGATIVE)
	x_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	x_btn.pressed.connect(_cancel_building.bind(entry))
	var bb := {Economy.CREDITS: PlanetProgress.stack_paid(entry)}
	bb.merge(PlanetProgress.stack_mats(entry))
	x_btn.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Cancel construction",
		"Calls off this building. Everything paid comes back:\n+" + Economy.cost_text(bb)))
	x_btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	row.add_child(x_btn)
	return row

## Icon for a building: its first output or Wonder support, else a factory.
func _building_icon(def: BuildingDef) -> String:
	var resources := def.planet_bonus if def.is_wonder else def.outputs
	for id: String in resources:
		if id == Economy.RAW:
			var rid := shown_raw_id()
			return rid if rid != Economy.RAW else UIIcons.RAW_PLACEHOLDER
		return id if Economy.INFO.has(id) else UIIcons.RAW_PLACEHOLDER
	return "factory"

## ListItem stats for a building entry: outputs, energy use, upkeep.
func _building_stats(pp: PlanetProgress, entry: Dictionary, def: BuildingDef, count: int) -> PackedStringArray:
	var out := PackedStringArray()
	var eff := ProductionManager.output_efficiency(pp, def)   # population / energy deficit
	for id: String in def.outputs:
		var v := ProductionManager.output_before_support(pp, entry, def, id)
		if id != Economy.ENERGY and id != Economy.POPULATION:
			v *= eff
		match id:
			Economy.ENERGY:     out.append("energy:+%s" % BuildingDef._num(snappedf(v, 0.1)))
			Economy.POPULATION: out.append("population:+%s" % Economy.fmt(v))
			Economy.RAW:
				var rid := shown_raw_id()
				out.append("%s:+%s" % [rid if rid != Economy.RAW else UIIcons.RAW_PLACEHOLDER, BuildingDef._num(snappedf(v, 0.1))])
			_: out.append("%s:+%s" % [id, BuildingDef._num(snappedf(v, 0.1))])
	var n := float(entry.get("amount", 1))
	for id: String in def.storage:
		out.append("warehouse:+%s %s" % [Economy.fmt(float(def.storage[id]) * n), Economy.INFO.get(id, {}).get("short", id)])
	for id: String in def.planet_bonus:
		out.append(":+%d%% %s" % [int(round(float(def.planet_bonus[id]) * n * 100.0)), Economy.INFO.get(id, {}).get("short", id)])
	if def.energy_flow() < 0.0:
		var etick := def.energy_flow() * float(count) * float(get_node("/root/SkillTree").get_energy_consume_mult())
		out.append("energy:%.0f" % etick)
	for id: String in def.inputs:
		var nm: String = Economy.INFO.get(id, {}).get("short", Economy.display_name(id))
		var icon_id := id if Economy.INFO.has(id) or Economy.is_raw(id) else UIIcons.RAW_PLACEHOLDER
		out.append("%s:−%s %s" % [icon_id, BuildingDef._num(float(def.inputs[id]) * n), nm])
	if def.pop_use() > 0:   # the people it puts to work (playtest 31.10)
		out.append("worker:%s" % Economy.fmt(float(def.pop_use()) * n))
	return out

## Output line of a building entry, from the production engine's own numbers.
func _entry_output_text(pp: PlanetProgress, entry: Dictionary, def: BuildingDef) -> String:
	var eff := ProductionManager.output_efficiency(pp, def)   # population / energy deficit
	var parts: Array[String] = []
	for id: String in def.outputs:
		var v := ProductionManager.output_before_support(pp, entry, def, id)
		if id != Economy.ENERGY and id != Economy.POPULATION:
			v *= eff
		match id:
			Economy.ENERGY:     parts.append("+%s ⚡" % BuildingDef._num(snappedf(v, 0.1)))
			Economy.POPULATION: parts.append("+%s pop" % Economy.fmt(v))
			Economy.RAW:        parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)), _raw_label()])
			_: parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)),
				Economy.INFO.get(id, {}).get("short", id)])
	var n := float(entry.get("amount", 1))
	for id: String in def.storage:
		parts.append("+%s %s storage" % [Economy.fmt(float(def.storage[id]) * n),
			Economy.INFO.get(id, {}).get("short", id)])
	for id: String in def.planet_bonus:
		parts.append("+%d%% %s" % [int(round(float(def.planet_bonus[id]) * n * 100.0)),
			Economy.INFO.get(id, {}).get("short", id)])
	return " // ".join(parts)

## Upkeep line of a building entry, e.g. "−4 Ferrite" or "−2 goods".
func _entry_input_text(entry: Dictionary, def: BuildingDef) -> String:
	var n := float(entry.get("amount", 1))
	var parts: Array[String] = []
	for id: String in def.inputs:
		var res_name: String = Economy.INFO.get(id, {}).get("short", Economy.display_name(id))
		parts.append("−%s %s" % [BuildingDef._num(float(def.inputs[id]) * n), res_name])
	return " // ".join(parts)

# ── Coloured tooltip text (BBCode) ──────────────────────────────────────────
const BB_BAD  := "#e36a6a"
const BB_GOOD := "#8ef59a"
const BB_WARN := "#ffb04a"
const BB_DIM  := "#8a93b0"

static func _bb(text: String, col: Variant) -> String:
	var hex: String = col if col is String else (col as Color).to_html(false)
	return "[color=#%s]%s[/color]" % [hex.trim_prefix("#"), text]

## "+4.2 cr" in the resource's colour (per cycle; energy a standing amount, population compact).
## True when a model makes something stored per cycle (housing and energy are
## standing amounts, not per cycle — no "/20s" for them).
static func _has_stock_output(def: BuildingDef) -> bool:
	for id: String in def.outputs:
		if id != Economy.ENERGY and id != Economy.POPULATION:
			return true
	return false

static func _shows_building_cycle(def: BuildingDef) -> bool:
	return _has_stock_output(def) or (def.is_wonder and not def.inputs.is_empty())

func _building_bonus_lines(def: BuildingDef, count: int) -> Array[String]:
	var lines: Array[String] = []
	for id: String in def.planet_bonus:
		var color := Economy.color_of(id)
		var label := "raw minerals" if def.is_wonder and id == Economy.RAW else PlanetTags.resource_label(id)
		var scope := "planet-wide" if def.planet_wide else "in this City"
		var percent := roundi(float(def.planet_bonus[id]) * count * 100.0)
		lines.append(UIIcons.bb(id, 11, color) + " " + _bb("+%d%% %s %s" % [percent, label, scope], color))
	return lines

## The icon a mine's "raw" output shows: the world's mineral when exactly one
## is discovered there and has an icon (10.11: Surface Quarry showed the raw
## placeholder, the workshop eating the same Ferrite its own icon), else `id`.
static func shown_raw_id(id: String = Economy.RAW) -> String:
	if id != Economy.RAW and not Economy.is_raw(id):
		return id
	var pd := GameState.get_planet_data(GameState.active_planet_seed)
	if pd == null:
		return id
	var known: Array[String] = []
	for r: Dictionary in Economy.raw_for_body(pd):
		if Economy.is_mineral_discovered(r["id"]):
			known.append(String(r["id"]))
	if Economy.is_raw(id):
		return id if UIIcons.has_icon(id) else Economy.RAW
	return known[0] if known.size() == 1 and UIIcons.has_icon(known[0]) else id

static func _res_bb(id: String, v: float, sgn := "+", _raw_name := "raw") -> String:
	if id == Economy.RAW:
		id = shown_raw_id()
	var num := Economy.fmt(absf(v)) if absf(v) >= 1000.0 else BuildingDef._num(snappedf(absf(v), 0.1))
	var col := Economy.color_of(id) if id != Economy.RAW else Color(0.85, 0.78, 0.70)
	# the resource's icon carries the unit (playtest 31.10: no "cr", no emoji);
	# a mineral without its own icon keeps its name
	if UIIcons.has_icon(id):
		return UIIcons.bb(id, 11, col) + " " + _bb(sgn + num, col)
	return _bb("%s%s %s" % [sgn, num, Economy.display_name(id)], col)

## Cost as icon amounts for an IconButton counter / ListItem badge:
## ["credits:101", "goods:5", ":30 Ferrite", "worker:125"].
static func _cost_items(cost: Dictionary, pop: int = 0) -> PackedStringArray:
	var out := PackedStringArray()
	if float(cost.get(Economy.CREDITS, 0.0)) > 0.0:
		out.append("credits:" + HUDManager.fmt_credits(float(cost[Economy.CREDITS])))
	for id: String in cost:
		if id == Economy.CREDITS:
			continue
		out.append(("%s:%s" % [id, Economy.fmt(float(cost[id]))]) if UIIcons.has_icon(id) \
			else (":%s %s" % [Economy.fmt(float(cost[id])), Economy.display_name(id)]))
	if pop > 0:
		out.append("worker:" + Economy.fmt(pop))
	return out

## What a mine digs up on the world in view: its discovered minerals by name
## ("Ferrite"), or "raw" before the first Production district surveys them.
func _raw_label() -> String:
	if current_data == null:
		return "raw"
	var names: Array[String] = []
	for r: Dictionary in Economy.raw_for_body(current_data):
		if Economy.is_mineral_discovered(r["id"]):
			names.append(String(r["name"]))
	return "raw" if names.is_empty() else "/".join(names)

## Cost line: credits (red when short) and workers (orange when housing runs out).
func _cost_bb(credits: float, pop: int, pd: PlanetData, pp: PlanetProgress) -> String:
	var parts: Array[String] = []
	if credits > 0.0:
		var ccol: Color = Economy.color_of(Economy.CREDITS) if GameState.credits >= credits else Color.html(BB_BAD)
		parts.append(UIIcons.bb(Economy.CREDITS, 11, ccol) + " " + _bb(HUDManager.fmt_credits(credits), ccol))
	if pop > 0 and pd != null and pp != null:
		var ok := Economy.free_population(pd, pp) >= pop
		var wcol: Color = Color(0.85, 0.88, 1.0) if ok else Color.html(BB_WARN)
		parts.append(UIIcons.bb("worker", 11, wcol) + " " + _bb(Economy.fmt(pop), wcol))
	return "   ".join(parts)

## Amounts the player gets ({id: amount}) as icons in their own colours (no
## "can you pay" red: a refund).
func _gain_bb(amounts: Dictionary) -> String:
	var parts: Array[String] = []
	for id: String in amounts:
		var v := float(amounts[id])
		if v <= 0.0:
			continue
		var col := Economy.color_of(id)
		parts.append((UIIcons.bb(id, 11, col) + " " + _bb(Economy.fmt(v), col)) if UIIcons.has_icon(id)
			else _bb("%s %s" % [Economy.fmt(v), Economy.display_name(id)], col))
	return "   ".join(parts) if not parts.is_empty() else _bb("nothing", BB_DIM)

## Tooltip text for a full cost ({credits, materials…}) plus workers; short
## parts in red.
func _full_cost_bb(cost: Dictionary, pop: int, pd: PlanetData, pp: PlanetProgress) -> String:
	var txt := _cost_bb(float(cost.get(Economy.CREDITS, 0.0)), pop, pd, pp)
	var mats: Array[String] = []
	for id: String in cost:
		if id == Economy.CREDITS:
			continue
		var need: float = float(cost[id])
		var mcol: Color = Economy.color_of(id) if Economy.payable_amount(id) >= need else Color.html(BB_BAD)
		mats.append((UIIcons.bb(id, 11, mcol) + " " + _bb(Economy.fmt(need), mcol)) if UIIcons.has_icon(id) \
			else _bb("%s %s" % [Economy.fmt(need), Economy.display_name(id)], mcol))
	if not mats.is_empty():
		txt += ("   " if txt != "" else "") + "   ".join(mats)
	return txt

## The build-list row under the mouse (its tip follows Shift / Ctrl live).
var _build_tip_ctx: Dictionary = {}
var _build_tip_key := ""

## A build-list row's tip (playtest 31.10), like a Market's Buy tip: the body
## has the description, the bonuses it gives, its build time and why it can't
## be built; the bulk sizes with the one in force lit; the bottom row has what
## the click buys makes and uses (cycle beside) and its whole cost, both for
## the number Shift / Ctrl would buy — updated the moment a key changes.
func _show_build_row_tip() -> void:
	var c := _build_tip_ctx
	if c.is_empty():
		return
	var row = c["row"]
	if not is_instance_valid(row) or not (row as Node).is_inside_tree():   # the list closed under the mouse
		_build_tip_ctx = {}
		TooltipManager.hide_tip()
		return
	var def: BuildingDef = c["def"]
	var poi: POIData = c["poi"]
	var pp: PlanetProgress = c["pp"]
	var planet: PlanetData = c["planet"]
	var want := _bulk_mode()
	var n := _bulk_preview(pp, def, poi)
	var live := _live_build_reason(c)
	var key := "%s|%d|%d|%s|%s|%s" % [def.building_id, want, n, live[0], live[1],
		Economy.can_pay(Economy.building_full_cost(pp, def, poi.label, n))]
	if key == _build_tip_key:
		return
	_build_tip_key = key
	var sk := get_node("/root/SkillTree")
	var body: Array[String] = [def.localized_description()]
	var bonus := _building_bonus_lines(def, n)
	for sid: String in def.storage:
		var scol: Color = Economy.color_of(sid) if sid != Economy.RAW else Color(0.85, 0.78, 0.70)
		bonus.append(UIIcons.bb("warehouse", 11, scol) + " " + _bb("+%s storage" % Economy.fmt(float(def.storage[sid]) * n), scol))
	if not bonus.is_empty():
		body.append("\n" + "\n".join(bonus))
	var b_time: float = def.construct_duration if def.construct_duration > 0.0 else def.tick_duration
	body.append(_bb("Build %.0fs%s" % [b_time, "  //  %d slots" % def.slot_cost if def.slot_cost > 1 else ""], BB_DIM))
	var cost := Economy.building_full_cost(pp, def, poi.label, n)
	var one := Economy.building_full_cost(pp, def, poi.label, 1)
	if not Economy.can_pay(one) and String(live[0]) == Economy.cost_block(one):
		body.append("\n" + _missing_bb(one))   # what's short, as icons (playtest 31.10)
	elif String(live[0]) != "":
		body.append("\n" + _bb("➡ " + String(live[0]), BB_WARN if live[1] else BB_BAD))
	if c["force"]:
		var fb := Trade.force_buy_cost(Economy.building_full_cost(pp, def, poi.label, 1))
		body.append(_bb("Click to Force Buy: %s credits buys what is missing and builds it  //  or press F" % Economy.fmt(fb), BB_GOOD if fb <= GameState.credits else BB_BAD))
	# the three click sizes, the one in force lit (as the Market's Buy tip)
	body.append("\n" + _bulk_options_bb())
	# bottom row: what it makes and uses │ the cost, for `n`
	var flow: Array[String] = []
	for oid: String in def.outputs:
		flow.append(_res_bb(oid, ProductionManager.output_before_support(pp, c["entry"], def, oid) * n, "+", _raw_label()))
	if def.energy_flow() < 0.0:
		flow.append(_res_bb(Economy.ENERGY, def.energy_flow() * n * float(sk.get_energy_consume_mult()), "−"))
	for iid: String in def.inputs:
		flow.append(_res_bb(iid, float(def.inputs[iid]) * n, "−"))
	var foot_l := (_cycle_bb(ProductionManager.building_cycle_sec(def)) + "   " if _shows_building_cycle(def) else "") + "   ".join(flow)
	var foot_r := (_bb("×%d  " % n, "#e8ecf6") if n > 1 else "") + _full_cost_bb(cost, int(c["pop"]) * n, planet, pp)
	TooltipManager.show_tip(String(c["title"]), "\n".join(body))
	TooltipManager.set_footer(foot_l, foot_r, Economy.can_pay(cost))

## [reason, enabled] for a building-picker row, read now: the reasons that
## change while the list is open (slots, cost, housing) are re-checked; the
## rest (unknown mineral, site, limit) come from the row (playtest 07.11).
func _live_build_reason(c: Dictionary) -> Array:
	if String(c.get("static_reason", "")) != "":
		return [String(c["static_reason"]), false]
	var def: BuildingDef = c["def"]
	var poi: POIData = c["poi"]
	var pp: PlanetProgress = c["pp"]
	var facility_block := def.facility_build_block(pp, poi)
	if facility_block != "":
		return [facility_block, false]
	var cost := Economy.building_full_cost(pp, def, poi.label)
	var has_slots := pp.district_slots(poi) - pp.slots_used_in_district(poi.label) >= def.slot_cost
	var can_pay := Economy.can_pay(cost)
	if not has_slots:
		return [Narrative.ui("course.no_slots"), false]
	if not can_pay:
		return [Economy.cost_block(cost), false]
	if ColonyTutorial.build_limit(c["planet"], poi, def.building_id) <= 0:
		return [Narrative.ui("course.other_building"), false]
	if Economy.free_population(c["planet"], pp) < def.pop_use():
		return ["Population will exceed housing: output drops until you build more homes.", true]
	return ["", true]

## What a cost is short of, as red icon amounts: "➡ [goods] 40  [fuel] 5".
func _missing_bb(cost: Dictionary) -> String:
	var bad := Color.html(BB_BAD)
	var parts: Array[String] = []
	for id: String in cost:
		var have := GameState.credits if id == Economy.CREDITS else Economy.payable_amount(id)
		var short := float(cost[id]) - have
		if short <= 0.0:
			continue
		var num := Economy.fmt(short)
		parts.append((UIIcons.bb(id, 11, bad) + " " + _bb(num, bad)) if UIIcons.has_icon(id)
			else _bb("%s %s" % [num, Economy.display_name(id)], bad))
	return _bb("➡ Missing  ", bad) + "  ".join(parts) if not parts.is_empty() else ""

## "[icon] 4  →  5  (+1)": a value before and after a change (a level up),
## the gain green; `icon` a resource id or a UIIcons name.
func _change_row(icon: String, before: float, after: float) -> String:
	var col := Economy.color_of(icon) if Economy.INFO.has(icon) else Color(0.78, 0.82, 0.92)
	if icon == Economy.RAW:
		col = Color(0.85, 0.78, 0.70)
	var f := func(v: float) -> String: return Economy.fmt(v) if absf(v) >= 1000.0 else BuildingDef._num(snappedf(v, 0.1))
	var d := after - before
	return "%s %s  →  %s%s" % [UIIcons.bb(icon, 11, col), _bb(String(f.call(before)), BB_DIM),
		_bb("[b]%s[/b]" % f.call(after), col),
		("   " + _bb("+" + String(f.call(d)), BB_GOOD)) if d > 0.0005 else ""]

## Click sizes for buying buildings (playtest 07.11: ×5 was the same as "all"
## in practice, districts rarely have 5 free slots):
##   ONE   a plain click
##   FILL  Shift / hold LT: every free slot the building fits, only if all of
##         them can be paid (nothing is bought otherwise)
##   MAX   Ctrl / Cmd / hold RT: as many as the resources pay for
## The pad's sizes sit on the triggers, not the shoulders: LB / RB step a
## building card (remove one / add one), so RB alone must add just one.
enum Bulk { ONE, FILL, MAX }
const BULK_LABELS := ["one", "Shift fill the slots", "Ctrl/Cmd as many as you can pay"]
const BULK_LABELS_PAD := ["one", "LT fill the slots", "RT as many as you can pay"]

## A trigger held down on any pad (bulk-buy size while the panel has focus).
static func _joy_trigger(right: bool) -> bool:
	var ax := JOY_AXIS_TRIGGER_RIGHT if right else JOY_AXIS_TRIGGER_LEFT
	for d in Input.get_connected_joypads():
		if Input.get_joy_axis(d, ax) > 0.5:
			return true
	return false

static func _bulk_mode() -> int:
	if Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META) or _joy_trigger(true):
		return Bulk.MAX
	if Input.is_key_pressed(KEY_SHIFT) or _joy_trigger(false):
		return Bulk.FILL
	return Bulk.ONE

## How many a click buys now (0: the click can't buy; FILL short of the full cost).
static func _bulk_n(pp: PlanetProgress, def: BuildingDef, poi: POIData) -> int:
	match _bulk_mode():
		Bulk.FILL:
			var room := Economy.building_room(pp, def, poi)
			return room if room > 0 and Economy.can_pay(Economy.building_full_cost(pp, def, poi.label, room)) else 0
		Bulk.MAX:
			return Economy.max_buildable(pp, def, poi, 999)
	return Economy.max_buildable(pp, def, poi, 1)

## How many the tip prices: what a click would buy, or for FILL the full room
## even when it can't be paid (its cost shows red).
static func _bulk_preview(pp: PlanetProgress, def: BuildingDef, poi: POIData) -> int:
	match _bulk_mode():
		Bulk.FILL:
			return maxi(1, Economy.building_room(pp, def, poi))
		Bulk.MAX:
			return maxi(1, Economy.max_buildable(pp, def, poi, 999))
	return 1

## "one  //  Shift fill the slots  //  Ctrl/Cmd …", the size in force lit.
func _bulk_options_bb() -> String:
	var mode := _bulk_mode()
	var labels: Array = BULK_LABELS_PAD if CursorManager.keys_mode and not Input.get_connected_joypads().is_empty() \
		else BULK_LABELS
	var opts: Array[String] = []
	for i in labels.size():
		opts.append(_bb(labels[i], "#e8ecf6" if i == mode else BB_DIM))
	return "  //  ".join(opts)

## Buys up to `want` of a model in a district with one payment (bulk buy) —
## never more than slots, limits and every part of the cost allow. Returns how
## many were queued (0 = nothing bought, error sound played).
func _buy_buildings(poi: POIData, planet: PlanetData, def: BuildingDef, want: int) -> int:
	if def.is_wonder:
		return 0
	var pp := GameState.get_planet(planet.seed)
	var n := Economy.max_buildable(pp, def, poi, mini(want, ColonyTutorial.build_limit(planet, poi, def.building_id)))
	if n <= 0 or not Economy.pay(Economy.building_full_cost(pp, def, poi.label, n)):
		AudioManager.play("error")
		return 0
	for _i in n:   # each building's own repeat price goes to the refund ledger
		var each := Economy.building_full_cost(pp, def, poi.label, 1)
		var mats := each.duplicate()
		mats.erase(Economy.CREDITS)
		pp.build_in_district(poi, def.building_id, "", float(each.get(Economy.CREDITS, 0.0)), mats)
	_on_buildings_queued(planet, def)
	return n

func _on_buildings_queued(planet: PlanetData, def: BuildingDef) -> void:
	AudioManager.play("construct")
	AchievementManager.notify_trigger(AchievementDef.Trigger.FIRST_BUILDING)
	ProductionManager.building_queued.emit(planet.seed, def.building_id)
	GameState.planet_progress_changed.emit(planet.seed)
	_refresh_overview_energy()

## "+4 cr // +0.5 ⚡" for an income dictionary (neighbour gains).
func _income_text(inc: Dictionary) -> String:
	var parts: Array[String] = []
	for id: String in inc:
		var v := float(inc[id])
		match id:
			Economy.ENERGY:     parts.append("+%s ⚡" % BuildingDef._num(v))
			Economy.POPULATION: parts.append("+%s pop" % Economy.fmt(v))
			_: parts.append("+%s %s" % [BuildingDef._num(v), Economy.INFO.get(id, {}).get("short", id)])
	return " // ".join(parts)

## Thin bar that fills over a district's base-income cycle (redraws itself).
## "+12 cr // +2 ⚡  //  20s cycle" — what a district makes on its own (ProductionManager.district_base).
func _district_base_text(pp: PlanetProgress, poi: POIData) -> String:
	var ddef := ProductionManager.district_def(poi)
	if ddef == null:
		return ""
	var parts: Array[String] = []
	var inc := ProductionManager.district_income_shown(pp, poi) if not poi.constructing and poi.label != "" \
		else ProductionManager.district_income_raw(current_data, poi)
	var stock := false
	for id: String in inc:
		var v: float = inc[id]
		match id:
			Economy.ENERGY:     parts.append("+%s ⚡" % BuildingDef._num(snappedf(v, 0.1)))
			Economy.POPULATION: parts.append("+%s pop" % Economy.fmt(v))
			Economy.RAW:        parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)), _raw_label()])
			_: parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)),
				Economy.INFO.get(id, {}).get("short", id)])
		stock = stock or (id != Economy.ENERGY and id != Economy.POPULATION)
	var txt := "  //  ".join(parts)
	if stock:
		txt += "  //  %s cycle" % ProductionManager.cycle_text(ProductionManager.district_cycle_sec(ddef))
	return txt

## A small key of a panel row: an icon and a short word (tooltip optional).
## `tex` replaces the UIIcons icon (e.g. the game's pixel mineral icon).
func _key_label(icon_id: String, text: String, tip: String = "", tex: Texture2D = null) -> Control:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var ic := TextureRect.new()
	ic.texture = tex if tex != null else UIIcons.get_icon(icon_id)
	ic.self_modulate = Color.WHITE if tex != null \
		else (Economy.color_of(icon_id) if Economy.INFO.has(icon_id) else UIStyle.color(&"text_subtle"))
	if tex != null:
		ic.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST   # pixel art stays crisp
	ic.custom_minimum_size = Vector2(12, 12)
	ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(ic)
	var l := Label.new()
	l.text = text
	l.theme_type_variation = &"SubLabel"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(l)
	box.mouse_filter = Control.MOUSE_FILTER_STOP if tip != "" else Control.MOUSE_FILTER_IGNORE
	if tip != "":
		box.mouse_entered.connect(func() -> void: TooltipManager.show_tip(text, tip))
		box.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	return box

## Outputs as icon chips, right-aligned and gliding when long: every amount per
## cycle ("+4"; energy and housing standing amounts), the cycle once at the end.
## `uses`: optional { "energy": net energy (signed), "workers": int } shown after
## the outputs, so the District + Buildings rows add up to the Total (playtest 07.11).
func _value_chips(values: Dictionary, cycle_sec: float, who: String = "", uses: Dictionary = {}) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var stock := false
	for id: String in values:
		var v := float(values[id])
		if absf(v) < 0.001:
			continue
		var chip := HBoxContainer.new()
		chip.add_theme_constant_override("separation", 2)
		chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ic := TextureRect.new()
		var shown := shown_raw_id(id)
		ic.texture = UIIcons.get_icon(shown)
		ic.self_modulate = Economy.color_of(shown) if shown != Economy.RAW else Color(0.85, 0.78, 0.70)
		ic.custom_minimum_size = Vector2(10, 10)
		ic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(ic)
		var l := Label.new()
		var num := Economy.fmt(v) if absf(v) >= 1000.0 else BuildingDef._num(snappedf(v, 0.1))
		l.text = "+%s" % num
		l.theme_type_variation = &"StatLabel"
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chip.add_child(l)
		row.add_child(chip)
		_hover_tip(chip, _res_title(id), _res_chip_tip(id, v, who))
		stock = stock or (id != Economy.ENERGY and id != Economy.POPULATION)
	if uses.has("energy") and absf(float(uses["energy"])) >= 0.05:
		var ev := float(uses["energy"])
		# yellow icon, red / green figure, like the Total row (playtest 12.11)
		row.add_child(_mini_chip("energy", ("+" if ev > 0.0 else "−") + BuildingDef._num(snappedf(absf(ev), 0.1)),
			Economy.color_of(Economy.ENERGY), "Energy",
			"Energy balance of %s: what it makes minus what it uses." % (who if who != "" else "this"),
			UIStyle.color(&"good") if ev > 0.0 else UIStyle.color(&"bad")))
	if int(uses.get("workers", 0)) > 0:
		row.add_child(_mini_chip("worker", Economy.fmt(float(uses["workers"])), Color(0.85, 0.88, 1.0), "Workers",
			"People working for %s." % (who if who != "" else "this")))
	if stock and cycle_sec > 0.0:
		var cc := HBoxContainer.new()
		cc.add_theme_constant_override("separation", 2)
		cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ci := TextureRect.new()
		ci.texture = UIIcons.get_icon("calendar")
		ci.self_modulate = Color(0.62, 0.70, 0.82)
		ci.custom_minimum_size = Vector2(10, 10)
		ci.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		ci.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		ci.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		ci.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cc.add_child(ci)
		var cl := Label.new()
		cl.text = ProductionManager.cycle_text(cycle_sec)
		cl.theme_type_variation = &"StatLabel"
		cl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cc.add_child(cl)
		row.add_child(cc)
		_hover_tip(cc, "Cycle", "The amounts beside it come in every %s (a colony month is 20 s of play). Research shortens it." % ProductionManager.cycle_text(cycle_sec))
	var m := MarqueeLabel.wrap(row)
	m.align = 1.0
	return m

## What a district's finished, running buildings make together per cycle (energy
## per second, housing as capacity), before City / planet supports.
func _district_buildings_sums(pp: PlanetProgress, poi: POIData) -> Dictionary:
	var sums := {}
	for e: Dictionary in pp.buildings_in_district(poi.label):
		if e.get("constructing", false):
			continue
		var def := BuildingDef.find(e.get("building_id", ""))
		if def == null:
			continue
		for id: String in def.outputs:
			sums[id] = float(sums.get(id, 0.0)) + ProductionManager.output_before_support(pp, e, def, id)
	return sums

## The cycle of a district's running buildings that make stock (the first one's;
## they nearly all share it), 0 when none does.
func _district_buildings_cycle(pp: PlanetProgress, poi: POIData) -> float:
	for e: Dictionary in pp.buildings_in_district(poi.label):
		var def := BuildingDef.find(e.get("building_id", ""))
		if def != null and not e.get("constructing", false) and _has_stock_output(def):
			return ProductionManager.building_cycle_sec(def)
	return 0.0

func _district_buildings_text(pp: PlanetProgress, poi: POIData) -> String:
	var sums := {}
	for e: Dictionary in pp.buildings_in_district(poi.label):
		if e.get("constructing", false):
			continue
		var def := BuildingDef.find(e.get("building_id", ""))
		if def == null:
			continue
		for id: String in def.outputs:
			sums[id] = float(sums.get(id, 0.0)) + ProductionManager.output_before_support(pp, e, def, id)
	var parts: Array[String] = []
	for id: String in sums:
		var v: float = sums[id]
		match id:
			Economy.ENERGY:     parts.append("+%s ⚡" % BuildingDef._num(snappedf(v, 0.1)))
			Economy.POPULATION: parts.append("+%s pop" % Economy.fmt(v))
			Economy.RAW:        parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)), _raw_label()])
			_: parts.append("+%s %s" % [BuildingDef._num(snappedf(v, 0.1)), Economy.INFO.get(id, {}).get("short", id)])
	return "  //  ".join(parts)

## District panel row: base income, the site multiplier (tooltip breaks it down)
## and the site-only buildings this spot unlocks.
func _build_district_base_row(poi: POIData, planet: PlanetData, pp: PlanetProgress) -> Control:
	var ddef := ProductionManager.district_def(poi)
	if ddef == null or ddef.base_outputs.is_empty():
		return null
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var row := HBoxContainer.new()
	var k := _key_label("district", "District", "What the district makes on its own; the Bonuses row shows what its spot adds.")
	var inc := ProductionManager.district_income_shown(pp, poi) if not poi.constructing and poi.label != "" \
		else ProductionManager.district_income_raw(current_data, poi)
	# workers split between the district and its buildings, and the buildings'
	# net energy, so these two rows add up to the Total above (playtest 07.11)
	var b_workers := 0
	var b_energy := 0.0
	var b_any := false
	# a building still going up shows nothing yet: its workers, energy and
	# output all appear together when it is done (playtest 12.11). Its workers
	# are already set aside (Economy.district_pop_used), the panel just waits.
	for e: Dictionary in pp.buildings_in_district(poi.label):
		var bdef := BuildingDef.find(e.get("building_id", ""))
		if bdef == null or e.get("constructing", false):
			continue
		b_any = true
		b_workers += bdef.pop_use() * int(e.get("amount", 1))
		b_energy += ProductionManager.entry_energy(pp, e)
	var d_workers := maxi(0, Economy.district_pop_used(pp, poi) - _constructing_workers(pp, poi) - b_workers)
	var v := _value_chips(inc, ProductionManager.district_cycle_sec(ddef), "the district itself", {"workers": d_workers})
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(k); row.add_child(v)
	box.add_child(row)
	# what the district's buildings make together, under its own income
	var bsum := _district_buildings_sums(pp, poi)
	bsum.erase(Economy.ENERGY)   # shown as the buildings' net energy instead
	if b_any:
		var brow := HBoxContainer.new()
		var bk := _key_label("factory", "Buildings", "What this district's buildings make together, the energy they use and the people they employ.")
		var bv := _value_chips(bsum, _district_buildings_cycle(pp, poi), "its buildings together",
			{"energy": b_energy, "workers": b_workers})
		bv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		brow.add_child(bk); brow.add_child(bv)
		box.add_child(brow)
	# Site-only buildings this spot unlocks
	var unlocked: Array[String] = []
	for b: BuildingDef in BuildingDef.for_poi_and_planet(poi.build_poi_type(), planet.planet_type, poi.is_orbital(), false, planet.seed):
		if (b.required_tag != "" or b.requires_coastal or not b.required_terrain.is_empty() or not b.required_features.is_empty()) \
				and b.site_block_reason(poi, planet) == "":
			unlocked.append(b.display_name)
	if not unlocked.is_empty():
		var u := Label.new()
		u.text = "Site unlocks: " + ", ".join(unlocked)
		u.autowrap_mode = TextServer.AUTOWRAP_WORD
		_apply_orbitron(u, 8)
		u.add_theme_color_override("font_color", Color(UIStyle.color(&"good"), 0.85))
		u.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(u)
	return box

## "LEVEL UP" row of the district panel: population pays for each new level.
func _build_district_level_row(poi: POIData, planet: PlanetData, pp: PlanetProgress, lv: int) -> Control:
	# scenes/ui/components/IconButton.tscn, Positive
	var btn := IconButton.create(Narrative.ui("course.level_up", {"level": lv, "next": lv + 1}), "upgrade", IconButton.Variant.POSITIVE)
	if ColonyTutorial.is_simulation() and ColonyTutorial.permits_level(planet, poi, false):
		_start_tut_node_pulse(btn)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var need := Economy.level_up_pop_for(poi, lv)
	var credits := Leveling.district_level_credits(lv)
	var slots_now := pp.district_slots(poi)
	var tip := ""
	if pp.is_district_upgrading(poi.label):
		btn.label_text = "UPGRADING…"
		btn.counter = "Lv %d → %d" % [lv, lv + 1]
		ProgressFill.attach(btn, _poi_bar_color(poi),
			func() -> float: return float(pp.district_upgrading.get(poi.label, 1.0)), true)
		btn.pressed.connect(func() -> void:
			_ask_cancel_upgrade("Capital level-up" if poi.is_city() else "district level-up", func() -> String:
				return "%s credits" % Economy.fmt(Settlement.cancel_level(pp, poi, false))))
		return btn
	elif lv >= Balance.cfg.max_district_level:
		btn.label_text = "MAX LEVEL"
		btn.counter = "Lv %d" % lv
		btn.disabled = true
	else:
		var items := PackedStringArray(["credits:" + Economy.fmt(credits)])
		if need > 0:
			items.append("worker:" + Economy.fmt(need))
		btn.counter_items = items
		_live_enable(btn, func() -> bool:
			return ColonyTutorial.permits_level(planet, poi, false) \
				and Leveling.district_level_block(planet, pp, poi) == "" and GameState.credits >= credits)
		var add_slots := PlanetProgress.slots_per_level(poi)
		# what the level changes, one icon row each: now → next (+gain), then
		# the slots; the cost in the bottom-right corner (playtest 31.10).
		# Built on each refresh: credits, workers and blocks change while it is up.
		var tip_fn := func() -> void:
			var rows: Array[String] = [_bb("Lv %d  →  [b]Lv %d[/b]" % [lv, lv + 1], "#e8ecf6"), ""]
			var inc := ProductionManager.district_income_shown(pp, poi)
			for rid: String in inc:
				var cur := float(inc[rid])
				if cur <= 0.0:
					continue
				var m_now := DistrictDef.level_mult(lv, poi, rid)
				var m_next := DistrictDef.level_mult(lv + 1, poi, rid)
				if is_equal_approx(m_now, m_next):
					continue
				rows.append(_change_row(rid, cur, cur * m_next / maxf(m_now, 0.0001)))
			rows.append(_change_row("factory", float(slots_now), float(slots_now + add_slots)))
			# no "Output ×1 → ×1.5" row: the rows above already show the gain (playtest 07.11)
			var block_now := Leveling.district_level_block(planet, pp, poi)
			if block_now != "":
				rows.append("\n" + _bb("➡ " + block_now, BB_BAD))
			elif Economy.free_population(planet, pp) < need:
				rows.append("\n" + _bb("Population will exceed housing: output drops until you build more homes.", BB_WARN))
			TooltipManager.show_tip("Level up Capital District" if poi.is_city() else "Level up %s" % poi.shown_name(), "\n".join(rows))
			TooltipManager.set_footer("", _cost_bb(credits, need, planet, pp), GameState.credits >= credits)
		btn.mouse_entered.connect(func() -> void: TooltipManager.live(tip_fn))
		btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		tip = ""   # shown above, with its footer
	if tip != "":
		btn.mouse_entered.connect(func() -> void:
			# a City's own district is its Capital District — not the City (that
			# levels from the City panel)
			TooltipManager.show_tip("Level up Capital District" if poi.is_city() else "Level up %s" % poi.shown_name(), tip))
		btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	btn.pressed.connect(func() -> void:
		TooltipManager.hide_tip()
		if _district_level_up(poi, planet):
			_build_district_panel(poi, planet))
	return btn

## `single`: one card of an unstacked list — no [+], its [−] demolishes this one.
func _build_production_bar(def: BuildingDef, pm_key: String, _planet_seed: int,
		count: int, poi: POIData, planet: PlanetData, pp: PlanetProgress,
		entry: Dictionary = {}, single := false) -> PanelContainer:
	var paused := ProductionManager.is_paused(pm_key)
	var fc     := def.output_color()

	# ── Spaceport: custom launch card ────────────────────────────────────────────
	if def.building_id == "spaceport":
		return _build_spaceport_card(def, pm_key, pp, poi, entry)

	# ListItem look (scenes/ui/components/ListItem.tscn): icon │ NAME [xN] / stats / [-][+] / cycle bar
	var badges: Array[String] = []
	if count > 1: badges.append("X%d" % count)
	if def.is_wonder: badges.append("WONDER")   # takes BuildingDef.WONDER_SLOTS slots
	var b_lv: int = entry.get("level", 1)
	if b_lv > 1: badges.append("Lv%d" % b_lv)
	var card := ListItem.create(def.localized_name().to_upper(), _building_icon(def), "  ".join(badges))
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if def.is_wonder:
		card.custom_minimum_size.y *= WONDER_CARD_HEIGHT_MULT
	if _shows_building_cycle(def):
		card.cycle = ProductionManager.cycle_text(ProductionManager.building_cycle_sec(def))
	card.icon_color = fc
	card.progress_color = fc
	card.progress = ProductionManager.get_progress(pm_key)
	card.show_stepper = true

	# the standard tip (playtest 31.10): description and bonuses above; what it
	# makes and uses with its cycle bottom-left; its workers bottom-right
	var tip_str := def.localized_description()
	var bonus := _building_bonus_lines(def, count)
	if not bonus.is_empty():
		tip_str += "\n\n" + "\n".join(bonus)
	var flow: Array[String] = []
	if not paused:
		for oid: String in def.outputs:
			flow.append(_res_bb(oid, ProductionManager.output_before_support(pp, entry, def, oid)))
	if def.energy_flow() < 0.0:
		flow.append(_res_bb(Economy.ENERGY, def.energy_flow() * float(count)
			* float(get_node("/root/SkillTree").get_energy_consume_mult()), "−"))
	for iid: String in def.inputs:
		flow.append(_res_bb(iid, float(def.inputs[iid]) * float(count), "−"))
	var foot_l := (_cycle_bb(ProductionManager.building_cycle_sec(def)) + "   " if _shows_building_cycle(def) and not paused else "") + "   ".join(flow)
	var foot_r := (UIIcons.bb("worker", 11, Color(0.85, 0.88, 1.0)) + " " + _bb(Economy.fmt(def.pop_use() * count), Color(0.85, 0.88, 1.0))) \
		if def.pop_use() > 0 else ""

	card.mouse_entered.connect(func() -> void:
		AudioManager.play("hover")
		TooltipManager.show_tip(def.localized_name(), tip_str)
		if foot_l != "" or foot_r != "":
			TooltipManager.set_footer(foot_l, foot_r))
	card.mouse_exited.connect(func() -> void:
		TooltipManager.hide_tip())
	# switching it off / on lives in its right-click menu (playtest 31.10: a
	# plain click paused buildings by accident)
	var cap_toggle_key := pm_key
	var cap_name := def.localized_name()
	card.clickable = false
	card.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_RIGHT:
			return
		card.accept_event()
		TooltipManager.hide_tip()
		var off := ProductionManager.is_user_paused(cap_toggle_key)
		var cmds: Array[GameCommand] = [GameCommand.make("toggle_building",
			"Resume" if off else "Pause",
			func() -> void: ProductionManager.toggle_user_pause(cap_toggle_key), Callable(),
			{"icon": "▶" if off else "⏸",
			 "tooltip": "Switch it back on." if off else "Switch it off: no output, no upkeep, no energy use until resumed."})]
		AudioManager.play("click")
		ContextMenu.open(self, cap_name, "Building  //  " + ("switched off" if off else "running"), cmds,
			get_viewport().get_mouse_position()))

	# [-] demolish one / [+] stack one more
	var cap_poi    := poi
	var cap_def    := def
	var cap_planet := planet
	var cap_entry  := entry  # dict reference for demolish
	var add_btn := card.get_node("Row/Body/Bottom/Stepper/Plus") as Button
	var rem_btn := card.get_node("Row/Body/Bottom/Stepper/Minus") as Button
	if ColonyTutorial.is_simulation() and poi == ColonyTutorial.panel_target(planet) and ColonyTutorial.permits_remove(entry):
		_start_tut_node_pulse(rem_btn)
	# Re-checked live: credits / slots / workers change while the panel is open
	var stack_state := func() -> Dictionary:
		var free_slots: int = pp.district_slots(cap_poi) - pp.slots_used_in_district(cap_poi.label)
		var cost := Economy.building_full_cost(pp, cap_def, cap_poi.label)
		return {"slots": free_slots >= cap_def.slot_cost, "credits": Economy.can_pay(cost), "cost": cost,
			"block": Economy.cost_block(cost), "pop": Economy.free_population(cap_planet, pp) >= cap_def.pop_use()}
	_live_enable(add_btn, func() -> bool:
		var st: Dictionary = stack_state.call()
		return st["slots"] and st["credits"])
	var stack_tip_fn := func() -> void:
		var st: Dictionary = stack_state.call()
		# priced for the click size held now (Shift / Ctrl), lit below (playtest 07.11)
		var n := _bulk_preview(pp, cap_def, cap_poi)
		var cost_n := Economy.building_full_cost(pp, cap_def, cap_poi.label, n)
		var head := "Stack one more %s" % cap_def.display_name if n <= 1 \
			else "Stack %d more %s" % [n, cap_def.display_name]
		var stack_tip := "%s\n\nCost  %s%s" % [head, _bb("×%d  " % n, "#e8ecf6") if n > 1 else "",
			_full_cost_bb(cost_n, cap_def.pop_use() * n, cap_planet, pp)]
		stack_tip += "  //  " + _bb("%d slot%s" % [cap_def.slot_cost * n, "s" if cap_def.slot_cost * n > 1 else ""],
			Color(0.75, 0.82, 1.0) if st["slots"] else Color.html(BB_BAD))
		if not st["slots"]:
			stack_tip += "\n\n" + _bb("➡ No free slots: level the district up", BB_BAD)
		elif not Economy.can_pay(cost_n):
			stack_tip += "\n\n" + _bb("➡ " + Economy.cost_block(cost_n), BB_BAD)
		elif Economy.free_population(cap_planet, pp) < cap_def.pop_use() * n:
			stack_tip += "\n\n" + _bb("Population will exceed housing: output drops until you build more homes.", BB_WARN)
		stack_tip += "\n\n" + _bulk_options_bb()
		TooltipManager.show_tip("+ " + cap_def.display_name, stack_tip)
	add_btn.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		TooltipManager.live(stack_tip_fn))
	add_btn.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())
	add_btn.pressed.connect(func() -> void:
		if _buy_buildings(cap_poi, cap_planet, cap_def, _bulk_n(pp, cap_def, cap_poi)) > 0:
			_build_district_panel(cap_poi, cap_planet))

	if single or def.is_wonder:
		add_btn.visible = false
	var tip_rem_title := "Remove one %s" % def.localized_name() if count > 1 else "Demolish %s" % def.localized_name()
	var _cap_pp := pp
	var _cap_planet2 := planet
	rem_btn.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER)
		if def.output_type == BuildingDef.OutputType.RAW_MINERAL or def.output_type == BuildingDef.OutputType.REFINED_MINERAL:
			var pd2: PlanetData = GameState.get_planet_data(_cap_planet2.seed)
			var tag2 := ResourceData.Tag.RAW_MINERAL if def.output_type == BuildingDef.OutputType.RAW_MINERAL else ResourceData.Tag.REFINED_MINERAL
			var res_list2 := GameState.get_body_resources_for(pd2).get_by_tag(tag2)
			var body_arr: Array = []
			for rd2 in res_list2:
				var rdd := rd2 as ResourceData
				body_arr.append(MineralIcon.make(rdd.tier, rdd.display_color))
				body_arr.append(" %s\n" % rdd.unique_name)
			TooltipManager.show_tip(tip_rem_title, body_arr)
		else:
			TooltipManager.show_tip(tip_rem_title, ""))
	rem_btn.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		TooltipManager.hide_tip())
	var do_remove := func() -> void:
		_remove_one_building(cap_entry)   # refunds at the Recycling rate
		GameState.planet_progress_changed.emit(cap_planet.seed)
		_build_district_panel(cap_poi, cap_planet)
	# 10.11: a click asks first; the keys' X / pad LB removes at once (LeftPanel),
	# B / RB adds one (as +); the arrows and Enter no longer step the card
	rem_btn.pressed.connect(func() -> void:
		ConfirmPanel.ask(self, tip_rem_title + "?",
			"You get back  %s" % _gain_bb(_refund_cost(cap_entry)), "REMOVE", do_remove))
	card.set_meta("key_remove", do_remove)
	card.set_meta("key_add", func() -> void:
		if add_btn.visible and not add_btn.disabled:
			add_btn.pressed.emit()
		else:
			AudioManager.play("denied"))

	# unstacked: the stack's other cards share its entry and cycle, so they ride along
	if single and _bar_meta.has(pm_key) and is_instance_valid(_bar_meta[pm_key].get("item", null)):
		(_bar_meta[pm_key].get_or_add("also", []) as Array).append(card)
	else:
		_bar_meta[pm_key] = {
			"item":        card,
			"planet_seed": pp.planet_seed,
			"def":         def,
			"fc":          fc,
			"entry":       entry,
			"count":       count,
		}
	_refresh_bar_label_status(pm_key)
	return card

## Spaceport card (revision 12.11: the old hand-built card, now a ListItem
## like every other building): its name and rocket icon, a status line under
## it; at the home world the Moon lander's build fills it, striped.
func _build_spaceport_card(def: BuildingDef, pm_key: String,
		pp: PlanetProgress, _poi: POIData, _entry: Dictionary = {}) -> PanelContainer:
	var card := ListItem.create(def.localized_name().to_upper(), "rocket", "", PackedStringArray(), "Operational")
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.icon_color = UIStyle.color(&"accent")
	card.progress_color = UIStyle.color(&"neutral_stroke")
	card.progress_striped = true
	card.clickable = false
	card.mouse_entered.connect(func() -> void:
		AudioManager.play("hover")
		TooltipManager.show_tip(def.localized_name(), def.localized_description()))
	card.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	# the Moon lander is built here: show its construction (GDD §20.4)
	if pp.planet_seed == GameState.home_planet_seed:
		var sp_refresh := func() -> void:
			if not is_instance_valid(card):
				return
			var ex := GameState.expedition("lander")
			var txt := "Operational"
			var prog := -1.0
			match String(ex.get("state", "")):
				"preparing":
					var left: float = float(ex.get("prep_left", 0.0))
					txt = "Building the Moon lander: %ds" % int(ceil(left))
					prog = 1.0 - left / GameState.LANDER_PREP_SEC
				"launching":
					txt = "Lander lifting off"
				"orbiting":
					txt = "Lander circling the planet"
			if card.description != txt:
				card.description = txt
			if not is_equal_approx(card.progress, prog):
				card.progress = prog
		sp_refresh.call()
		var sp_timer := Timer.new()
		sp_timer.wait_time = 0.25
		sp_timer.autostart = true
		sp_timer.timeout.connect(sp_refresh)
		card.add_child(sp_timer)

	_bar_meta[pm_key] = {
		"planet_seed": pp.planet_seed,
	}

	return card

## Register all built-in mission task types into MissionTaskRegistry.
func _register_mission_tasks() -> void:
	# ── Move to Orbit ────────────────────────────────────────────────────────
	var move_orbit := MissionTaskDef.new()
	move_orbit.task_type       = "move_orbit"
	move_orbit.display_name    = "Move to Orbit"
	move_orbit.required_status = ["on_pad"]
	move_orbit.produced_status = "in_orbit"
	move_orbit.build_params_ui = func(_c: Control, _e: Dictionary, _oc: Callable, _ctx: Dictionary) -> void: pass
	move_orbit.estimate_cost   = func(_e: Dictionary, _ctx: Dictionary) -> float: return 80.0
	MissionTaskRegistry.register(move_orbit)

	# ── Move to Station ──────────────────────────────────────────────────────
	var move_station := MissionTaskDef.new()
	move_station.task_type       = "move_station"
	move_station.display_name    = "Move to Station"
	move_station.required_status = ["on_pad", "in_orbit"]
	move_station.produced_status = "at_station:{target_id}"
	move_station.build_params_ui = func(cont: Control, e: Dictionary, on_change: Callable, ctx: Dictionary) -> void:
		for ch in cont.get_children(): ch.queue_free()

		var rebuild_ms := func() -> void:
			move_station.build_params_ui.call(cont, e, on_change, ctx)

		var ms_vbox := VBoxContainer.new()
		ms_vbox.add_theme_constant_override("separation", 3)
		ms_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ms_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cont.add_child(ms_vbox)

		# ── Station selector ──────────────────────────────────────────────────────
		var stations: Array = (ctx.get("ships", []) as Array).filter(
			func(s: ShipData) -> bool: return s.ship_type == "station")
		var st_row := HBoxContainer.new()
		st_row.add_theme_constant_override("separation", 6)
		ms_vbox.add_child(st_row)

		if stations.is_empty():
			var lbl := Label.new()
			lbl.text = "No stations in orbit"
			lbl.add_theme_font_size_override("font_size", 7)
			lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"bad"), 0.75))
			lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			st_row.add_child(lbl)
		else:
			if not e.has("target_id") or not stations.any(func(s: ShipData) -> bool: return s.ship_id == e["target_id"]):
				e["target_id"] = (stations[0] as ShipData).ship_id
				on_change.call()
			for st: ShipData in stations:
				var cap_st: ShipData = st
				var is_sel: bool = e.get("target_id", "") == st.ship_id
				var btn := IconButton.create_text(st.ship_name.to_upper(),
					IconButton.Variant.NEUTRAL if is_sel else IconButton.Variant.DEFAULT)   # selected = Neutral
				btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
				btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
				btn.pressed.connect(func() -> void:
					e["target_id"] = cap_st.ship_id
					on_change.call()
					rebuild_ms.call())
				st_row.add_child(btn)

		# ── Rendezvous actions ────────────────────────────────────────────────────
		if not e.has("rendezvous_tasks"):
			e["rendezvous_tasks"] = []
		var rdv_tasks: Array = e["rendezvous_tasks"]

		# Simulate cargo through rdv tasks in order so each task sees correct remaining capacity.
		var rdv_base: Dictionary = ctx.get("state_before", {"status": "on_pad", "cargo": {}})
		var rdv_running_cargo: Dictionary = (rdv_base.get("cargo", {}) as Dictionary).duplicate()

		for i: int in rdv_tasks.size():
			var rt: Dictionary = rdv_tasks[i]
			var rdef: MissionTaskDef = MissionTaskRegistry.get_def(rt.get("type", ""))
			var rt_row := HBoxContainer.new()
			rt_row.add_theme_constant_override("separation", 4)
			ms_vbox.add_child(rt_row)
			var rt_lbl := Label.new()
			rt_lbl.text = rdef.display_name if rdef != null else rt.get("type", "?")
			rt_lbl.add_theme_font_size_override("font_size", 7)
			rt_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
			rt_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			rt_lbl.custom_minimum_size = Vector2(44, 0)
			rt_row.add_child(rt_lbl)
			var rt_params := HBoxContainer.new()
			rt_params.add_theme_constant_override("separation", 3)
			rt_params.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			if rdef != null and rdef.build_params_ui.is_valid():
				var rdv_ctx: Dictionary = ctx.duplicate()
				rdv_ctx["rdv_station_id"] = e.get("target_id", "")
				rdv_ctx["state_before"] = {"status": rdv_base.get("status", "on_pad"), "cargo": rdv_running_cargo.duplicate()}
				rdef.build_params_ui.call(rt_params, rt, func() -> void: on_change.call(), rdv_ctx)
			rt_row.add_child(rt_params)
			# Advance running cargo for the next rdv task
			match rt.get("type", ""):
				"deliver":
					for k: String in (rt.get("cargo", {}) as Dictionary).keys():
						rdv_running_cargo[k] = maxi(0, rdv_running_cargo.get(k, 0) - int((rt["cargo"] as Dictionary)[k]))
				"pickup":
					var res: String = rt.get("transfer_resource", "")
					if res != "": rdv_running_cargo[res] = rdv_running_cargo.get(res, 0) + int(rt.get("transfer_amount", 0))
			var cap_i: int = i
			var del_btn := IconButton.create("", "close", IconButton.Variant.NEGATIVE)
			del_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
			del_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
			del_btn.pressed.connect(func() -> void:
				rdv_tasks.remove_at(cap_i)
				on_change.call()
				rebuild_ms.call())
			rt_row.add_child(del_btn)

		# "+" Add — driven by the registry, same DI pattern as the main chain.
		# Any task registered with required_status containing "__nested__" shows up here.
		var add_btn := _make_mission_add_btn("+ Add")
		var cap_pv      := self   # explicit capture — nested lambdas can lose implicit self
		var cap_rdv     := rdv_tasks
		var cap_ctx     := ctx
		var cap_btn     := add_btn
		var cap_overlay := ctx.get("_overlay", null) as Control
		add_btn.pressed.connect(func() -> void:
			var stype: String = (cap_ctx.get("entry", {}) as Dictionary).get("ship_type", "shuttle")
			cap_pv._show_rdv_add_popup(cap_btn, cap_rdv, stype, cap_overlay, func() -> void:
				on_change.call()
				rebuild_ms.call()))
		ms_vbox.add_child(add_btn)
	move_station.estimate_cost = func(_e: Dictionary, _ctx: Dictionary) -> float: return 40.0
	MissionTaskRegistry.register(move_station)

	# ── Pick Up (nested inside Move to Station only — not shown in main chain) ──
	var pickup := MissionTaskDef.new()
	pickup.task_type       = "pickup"
	pickup.display_name    = "Take"
	pickup.required_status = ["__nested__"]
	pickup.produced_status = ""  # stays at same station
	pickup.build_params_ui = func(cont: Control, e: Dictionary, on_change: Callable, ctx: Dictionary) -> void:
		var res_id: String = e.get("transfer_resource", "")
		var rdv_id: String = ctx.get("rdv_station_id", "")
		var pp_ref: PlanetProgress = ctx.get("pp", null)
		var state_before: Dictionary = ctx.get("state_before", {"cargo": {}})
		var ship_cap: int = _sp_cargo_capacity((ctx.get("entry", {}) as Dictionary).get("ship_type", "shuttle"))
		var cargo_weight: int = 0
		for v in (state_before.get("cargo", {}) as Dictionary).values(): cargo_weight += int(v)
		var remaining_cap: int = maxi(0, ship_cap - cargo_weight)
		var station_has: int = remaining_cap
		if rdv_id != "" and pp_ref != null:
			for s: ShipData in ShipManager.ships_for(pp_ref.planet_seed):
				if s.ship_id == rdv_id:
					station_has = int(s.cargo.get(res_id, 0))
					break
		var max_amt: int = mini(station_has, remaining_cap)
		_build_res_icon_ui(cont, e, "transfer_resource", res_id,
			e.get("transfer_amount", 10), max_amt, on_change, ctx, null, rdv_id, {})
	pickup.estimate_cost = func(_e: Dictionary, _ctx: Dictionary) -> float: return 0.0
	MissionTaskRegistry.register(pickup)

	# ── Deliver (nested inside Move to Station only) ─────────────────────────
	var deliver := MissionTaskDef.new()
	deliver.task_type       = "deliver"
	deliver.display_name    = "Drop"
	deliver.required_status = ["__nested__"]
	deliver.produced_status = ""  # stays at same station
	deliver.build_params_ui = func(cont: Control, e: Dictionary, on_change: Callable, ctx: Dictionary) -> void:
		var cargo: Dictionary = e.get("cargo", {})
		var res_id: String = cargo.keys()[0] if not cargo.is_empty() else ""
		# state_before = what the ship carries at rendezvous = valid resources to drop
		var state_before: Dictionary = ctx.get("state_before", {"cargo": {}})
		var cargo_at_rdv: Dictionary = state_before.get("cargo", {})
		var max_amt: int = int(cargo_at_rdv.get(res_id, 0)) if res_id != "" else 0
		_build_res_icon_ui(cont, e, "_deliver_res", res_id,
			cargo.get(res_id, 10), max_amt, on_change, ctx, ctx.get("pp", null), "", cargo_at_rdv)
	deliver.estimate_cost = func(_e: Dictionary, _ctx: Dictionary) -> float: return 0.0
	MissionTaskRegistry.register(deliver)

	# ── Take from Planet Storage (top-level, loads resource at launch) ───────
	var pick_planet := MissionTaskDef.new()
	pick_planet.task_type       = "pick_planet"
	pick_planet.display_name    = "Take"
	pick_planet.required_status = ["on_pad"]
	pick_planet.produced_status = "on_pad"  # stays on pad, cargo loaded at launch
	pick_planet.build_params_ui = func(cont: Control, e: Dictionary, on_change: Callable, ctx: Dictionary) -> void:
		var pp_ref: PlanetProgress = ctx.get("pp", null)
		var cargo: Dictionary = e.get("cargo", {})
		var res_id: String = cargo.keys()[0] if not cargo.is_empty() else ""
		# state_before = cargo already loaded by prior pick_planet tasks
		var state_before: Dictionary = ctx.get("state_before", {"cargo": {}})
		var ship_cap: int = _sp_cargo_capacity((ctx.get("entry", {}) as Dictionary).get("ship_type", "shuttle"))
		var cargo_weight: int = 0
		for v in (state_before.get("cargo", {}) as Dictionary).values(): cargo_weight += int(v)
		var remaining_cap: int = maxi(0, ship_cap - cargo_weight)
		var stored_amt: int = int(GameState.global_resources.get(res_id, 0)) if res_id != "" else remaining_cap
		var max_amt: int = mini(stored_amt, remaining_cap)
		_build_res_icon_ui(cont, e, "_pick_planet_res", res_id,
			cargo.get(res_id, 10), max_amt, on_change, ctx, pp_ref)
	pick_planet.estimate_cost = func(_e: Dictionary, _ctx: Dictionary) -> float: return 0.0
	MissionTaskRegistry.register(pick_planet)

	# ── Land ─────────────────────────────────────────────────────────────────
	var land := MissionTaskDef.new()
	land.task_type       = "land"
	land.display_name    = "Land"
	land.required_status = ["in_orbit", "at_station:*"]
	land.produced_status = "on_pad"
	land.build_params_ui = func(_c: Control, _e: Dictionary, _oc: Callable, _ctx: Dictionary) -> void: pass
	land.estimate_cost   = func(_e: Dictionary, _ctx: Dictionary) -> float: return 30.0
	MissionTaskRegistry.register(land)

	# ── Deploy (Station only) ─────────────────────────────────────────────────
	var deploy := MissionTaskDef.new()
	deploy.task_type            = "deploy"
	deploy.display_name         = "Deploy Station"
	deploy.required_status      = ["in_orbit"]
	deploy.required_ship_types  = ["station"]
	deploy.produced_status      = "on_pad"  # mission ends — station stays in orbit
	deploy.build_params_ui = func(_c: Control, _e: Dictionary, _oc: Callable, _ctx: Dictionary) -> void: pass
	deploy.estimate_cost   = func(_e: Dictionary, _ctx: Dictionary) -> float: return 0.0
	MissionTaskRegistry.register(deploy)

## Builds the icon + slider row used by Take/Drop task params.
## cont       — parent HBox to add widgets into
## e          — task entry dict (mutated on change)
## res_key    — which popup key to use ("transfer_resource"|"_deliver_res"|"_pick_planet_res")
## amt_getter — Callable() → int   : reads current amount from e
## amt_setter — Callable(int)      : writes amount back to e
## max_amt    — upper bound for slider (0 = use ship capacity)
## on_change  — rebuild signal
## ctx        — task context (pp, _overlay, etc.)
## popup_pp   — PlanetProgress for popup filtering (planet storage)
## rdv_station_id, pending_cargo — forwarded to resource popup
func _build_res_icon_ui(cont: Control, e: Dictionary,
		res_key: String, res_id: String, amount: int, max_amt: int,
		on_change: Callable, ctx: Dictionary, popup_pp: PlanetProgress,
		rdv_station_id: String = "", pending_cargo: Dictionary = {}) -> void:
	var rd: ResourceData = GameState.known_resources.get(res_id, null) if res_id != "" else null
	var ph: Control = ctx.get("_overlay", null) as Control
	# For station-cargo filtering (pickup task), rdv_pp is the planet pp from ctx
	var rdv_pp: PlanetProgress = ctx.get("pp", null) if rdv_station_id != "" else null

	if rd == null:
		# No resource selected yet — show a plain "Pick…" button
		var pick_btn := _make_mission_add_btn("Pick resource…")
		pick_btn.pressed.connect(func() -> void:
			_mission_show_resource_popup(cont, e, res_key, on_change,
				popup_pp, ph, rdv_station_id, rdv_pp, pending_cargo, ctx))
		cont.add_child(pick_btn)
		return

	# ── Icon chip (clickable to reopen picker) ─────────────────────
	var icon_card := _mineral_grid_card(rd, 0.0, false)
	icon_card.custom_minimum_size = Vector2(30, 30)
	icon_card.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	icon_card.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	icon_card.gui_input.connect(func(ev: InputEvent) -> void:
		if not (ev is InputEventMouseButton): return
		var mev := ev as InputEventMouseButton
		if not (mev.pressed and mev.button_index == MOUSE_BUTTON_LEFT): return
		_mission_show_resource_popup(cont, e, res_key, on_change,
			popup_pp, ph, rdv_station_id, rdv_pp, pending_cargo, ctx))
	cont.add_child(icon_card)

	# ── Slider ─────────────────────────────────────────────────────
	var real_max: int = maxi(1, max_amt)
	var slider := HSlider.new()
	slider.min_value  = 1
	slider.max_value  = real_max
	slider.step       = 1
	slider.value      = clamp(amount, 1, real_max)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size   = Vector2(70, 0)
	slider.add_theme_constant_override("grabber_offset", 0)
	cont.add_child(slider)

	# ── Amount label ───────────────────────────────────────────────
	var val_lbl := Label.new()
	val_lbl.text = str(int(slider.value))
	val_lbl.custom_minimum_size = Vector2(22, 0)
	val_lbl.add_theme_font_size_override("font_size", 7)
	val_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_bright"))
	val_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cont.add_child(val_lbl)

	slider.value_changed.connect(func(v: float) -> void:
		val_lbl.text = str(int(v))
		# Write back via res_key convention
		if res_key == "transfer_resource":
			e["transfer_amount"] = int(v)
		else:  # _deliver_res or _pick_planet_res → cargo dict
			e["cargo"] = {res_id: int(v)}
		on_change.call())

## Show a resource picker popup for mission task params.
## Small styled "+" button used to add nested (DI) mission sub-tasks.
func _make_mission_add_btn(label_text: String) -> Button:
	var btn := IconButton.create(label_text.trim_prefix("+ ").to_upper(), "new", IconButton.Variant.NEUTRAL)
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	return btn

## Dependency-injected dropdown for "On Rendezvous" sub-tasks — lists whatever
## is registered in MissionTaskRegistry under the "__nested__" status, same as
## the top-level chain's "+ Add Step" dropdown.
func _show_rdv_add_popup(anchor: Control, rdv_tasks: Array, ship_type: String,
		popup_host: Control, on_added: Callable) -> void:
	var available: Array = MissionTaskRegistry.get_available("__nested__", ship_type)
	if available.is_empty():
		return
	var popup := PanelContainer.new()
	popup.theme_type_variation = &"TooltipPanel"
	popup.z_index = 215

	var pvbox := VBoxContainer.new()
	pvbox.add_theme_constant_override("separation", 3)
	popup.add_child(pvbox)

	var rdv_backdrop: Control = null

	for def: MissionTaskDef in available:
		var cap_def: MissionTaskDef = def
		var btn := IconButton.create(cap_def.display_name.to_upper(), "notes")
		btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		btn.pressed.connect(func() -> void:
			rdv_tasks.append({"type": cap_def.task_type})
			if is_instance_valid(rdv_backdrop): rdv_backdrop.queue_free()
			popup.queue_free()
			on_added.call())
		pvbox.add_child(btn)

	# Add popup inside the Mission Builder overlay so mouse_filter doesn't block it.
	# Fall back to viewport if overlay not available (e.g. called outside builder).
	var anchor_global: Vector2 = anchor.get_global_rect().position + Vector2(0, anchor.size.y + 2)
	if popup_host != null and is_instance_valid(popup_host):
		var backdrop := ColorRect.new()
		backdrop.color = Color(0, 0, 0, 0)
		backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
		backdrop.z_index = 214
		backdrop.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
				if is_instance_valid(backdrop): backdrop.queue_free()
				if is_instance_valid(popup): popup.queue_free())
		popup_host.add_child(backdrop)
		rdv_backdrop = backdrop
		popup.position = anchor_global - popup_host.get_global_rect().position
		popup_host.add_child(popup)
	else:
		popup.global_position = anchor_global
		anchor.get_viewport().add_child(popup)

func _mission_show_resource_popup(anchor: Control, entry: Dictionary,
		key: String, on_change: Callable, pp_ref: PlanetProgress = null,
		popup_host: Control = null, rdv_station_id: String = "",
		rdv_pp: PlanetProgress = null, pending_cargo: Dictionary = {},
		orig_ctx: Dictionary = {}) -> void:
	var popup := PanelContainer.new()
	popup.theme_type_variation = &"TooltipPanel"
	popup.z_index = 220
	popup.custom_minimum_size = Vector2(220, 0)

	var pvbox := VBoxContainer.new()
	pvbox.add_theme_constant_override("separation", 6)
	popup.add_child(pvbox)

	# Resolve resource list — priority: pending_cargo > station filter > pp storage > all known
	var resources: Array = []
	if not pending_cargo.is_empty():
		resources = pending_cargo.keys()
	elif rdv_station_id != "" and rdv_pp != null:
		for s: ShipData in ShipManager.ships_for(rdv_pp.planet_seed):
			if s.ship_id == rdv_station_id:
				resources = s.cargo.keys()
				break
		if resources.is_empty():
			var empty_lbl := Label.new()
			empty_lbl.text = "Station has no cargo"
			empty_lbl.add_theme_font_size_override("font_size", 7)
			empty_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"bad"), 0.75))
			pvbox.add_child(empty_lbl)
	elif pp_ref != null:
		resources = GameState.global_resources.keys()
		resources = resources.filter(func(r: String) -> bool: return GameState.global_resources.get(r, 0.0) >= 1.0)
	else:
		resources = GameState.known_resources.keys()

	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 5)
	flow.add_theme_constant_override("v_separation", 5)
	pvbox.add_child(flow)

	for res_id: String in resources:
		var cap_id: String = res_id
		var rd: ResourceData = GameState.known_resources.get(res_id, null)
		if rd == null: continue

		var card := _mineral_grid_card(rd, 0.0, false)
		card.custom_minimum_size = Vector2(44, 44)
		# mouse_filter is STOP from _mineral_grid_card; gui_input gives us click detection.
		card.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		card.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		card.gui_input.connect(func(ev: InputEvent) -> void:
			if not (ev is InputEventMouseButton): return
			var mev := ev as InputEventMouseButton
			if not (mev.pressed and mev.button_index == MOUSE_BUTTON_LEFT): return
			if key == "_deliver_res" or key == "_pick_planet_res":
				var old_cargo: Dictionary = entry.get("cargo", {})
				var old_amt: int = old_cargo.values()[0] if not old_cargo.is_empty() else 10
				entry["cargo"] = {cap_id: old_amt}
			else:
				entry[key] = cap_id
			on_change.call()
			popup.queue_free()
			if not is_instance_valid(anchor): return
			for ch in anchor.get_children(): ch.queue_free()
			var def: MissionTaskDef = MissionTaskRegistry.get_def(entry.get("type", ""))
			if def != null and def.build_params_ui.is_valid():
				# Preserve full orig_ctx (includes state_before) so capacity limits survive rebuild
				var rebuild_ctx: Dictionary = orig_ctx.duplicate() if not orig_ctx.is_empty() \
					else ({} if popup_host == null else {"_overlay": popup_host})
				if popup_host != null and not rebuild_ctx.has("_overlay"):
					rebuild_ctx["_overlay"] = popup_host
				def.build_params_ui.call(anchor, entry, on_change, rebuild_ctx))
		flow.add_child(card)

	# Host popup inside the builder overlay so it's above the mouse_filter=STOP overlay.
	var anchor_global: Vector2 = anchor.get_global_rect().position + Vector2(0, 18)
	if popup_host != null and is_instance_valid(popup_host):
		popup.position = anchor_global - popup_host.get_global_rect().position
		popup_host.add_child(popup)
	else:
		popup.global_position = anchor_global
		anchor.get_viewport().add_child(popup)

## Convert a task chain into legacy entry fields for the launch system.
func _sp_apply_mission_to_entry(entry: Dictionary, tasks: Array) -> void:
	entry.erase("destination_ship_id")
	entry.erase("transfer_dir")
	entry.erase("transfer_resource")
	entry.erase("transfer_amount")
	entry.erase("cargo")
	for t: Dictionary in tasks:
		match t.get("type", ""):
			"pick_planet":
				# Merge into cargo so multiple take tasks stack
				var cur: Dictionary = entry.get("cargo", {})
				for k: String in (t.get("cargo", {}) as Dictionary).keys():
					cur[k] = (t["cargo"] as Dictionary)[k]
				entry["cargo"] = cur
			"move_station":
				entry["destination_ship_id"] = t.get("target_id", "")
				# Apply first pickup/deliver from rendezvous_tasks as legacy fields
				for rt: Dictionary in t.get("rendezvous_tasks", []):
					match rt.get("type", ""):
						"pickup":
							entry["transfer_dir"]      = "pickup"
							entry["transfer_resource"] = rt.get("transfer_resource", "")
							entry["transfer_amount"]   = rt.get("transfer_amount", 0)
						"deliver":
							entry["transfer_dir"] = "deliver"
							entry["cargo"]        = rt.get("cargo", {}).duplicate()
			"deploy":
				pass
			"land":
				entry["auto_land"] = true

## Execute the current task in ship.mission_tasks at mission_task_index.
func _advance_mission(ship: ShipData) -> void:
	if _orbital_layer == null or not is_instance_valid(_orbital_layer):
		return
	if ship.mission_task_index >= ship.mission_tasks.size():
		return
	var task: Dictionary = ship.mission_tasks[ship.mission_task_index]
	var ttype: String = task.get("type", "")
	match ttype:
		"move_station":
			var dest_id: String = task.get("target_id", "")
			if dest_id != "":
				ship.rendezvous_base_speed = ship.orbit_speed
				ship.rendezvous_target_id  = dest_id
				_orbital_layer._reveal[ship.ship_id] = {"progress": 1.0, "spawn_angle": ship.orbit_angle}
		"land":
			_orbital_layer._reveal[ship.ship_id] = {"progress": 1.0, "spawn_angle": ship.orbit_angle}
			_orbital_layer.start_landing(ship)
		"deploy":
			pass

## Helper: generate next ship name (Pioneer I, II, …) based on how many ships exist.
func _sp_next_ship_name(planet_seed: int) -> String:
	var n := ShipManager.ships_for(planet_seed).size() + 1
	return "Pioneer " + _roman_numeral(n)

func _roman_numeral(n: int) -> String:
	const NUMS := [1000,900,500,400,100,90,50,40,10,9,5,4,1]
	const SYMS := ["M","CM","D","CD","C","XC","L","XL","X","IX","V","IV","I"]
	var r := ""
	for i in NUMS.size():
		while n >= NUMS[i]:
			r += SYMS[i]
			n -= NUMS[i]
	return r

## Shared button style for spaceport actions.
## Idle phase: "Prep Launch" button.
func _sp_build_idle(left_vbox: VBoxContainer, hbox: HBoxContainer,
		_def: BuildingDef, pm_key: String, pp: PlanetProgress,
		_poi: POIData, entry: Dictionary, rebuild_sp: Callable) -> void:
	# Auto-dequeue: if missions are queued, start the next one immediately
	var queue: Array = entry.get("mission_queue", [])
	if not queue.is_empty():
		var item: Dictionary = queue.pop_front()
		entry["mission_queue"] = queue
		entry["ship_name"]     = item.get("ship_name", _sp_next_ship_name(pp.planet_seed))
		entry["ship_type"]     = item.get("ship_type", "shuttle")
		entry["mission_tasks"] = item.get("mission_tasks", [])
		entry["repeat_cycle"]  = item.get("repeat_cycle", 0.0)
		_sp_apply_mission_to_entry(entry, entry["mission_tasks"])
		var used_q: int = _sp_cargo_used(entry)
		var cost_q: int = _sp_launch_cost(entry.get("ship_type", "shuttle"), used_q)
		if GameState.spend_credits(float(cost_q)):
			var src_pq := GameState.get_planet(pp.planet_seed)
			if src_pq != null:
				for res_q: String in entry.get("cargo", {}):
					GameState.global_resources[res_q] = maxf(0.0,
						GameState.global_resources.get(res_q, 0.0) - float(entry["cargo"][res_q]))
			entry["phase"] = "preparing"
			entry["effective_duration"] = 20.0
			entry.erase("cooldown_only")
			_bar_meta.erase(pm_key)
			if ProductionManager.is_user_paused(pm_key):
				ProductionManager.toggle_user_pause(pm_key)
			rebuild_sp.call()
		return

	var status := Label.new()
	status.text = "Ready"
	_apply_orbitron(status, 8)
	status.add_theme_color_override("font_color", Color(UIStyle.color(&"good"), 0.80))
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(status)

	var btn := IconButton.create("PREPARE MISSION", "rocket", IconButton.Variant.NEUTRAL)
	btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	btn.pressed.connect(func() -> void:
		# Toggle: if already open, close it
		if _mission_builder_overlay != null and is_instance_valid(_mission_builder_overlay):
			_mission_builder_overlay.queue_free()
			_mission_builder_overlay = null
			return
		if not entry.has("ship_name"):
			entry["ship_name"] = _sp_next_ship_name(pp.planet_seed)
		entry["ship_type"] = "shuttle"
		var planet_cont: Control = planet_renderer.get_parent()
		var ctx := {
			"planet_seed":   pp.planet_seed,
			"pp":            pp,
			"font":          _orbitron,
			"entry":         entry,
			"ships":         ShipManager.ships_for(pp.planet_seed),
			"default_name":  entry.get("ship_name", _sp_next_ship_name(pp.planet_seed)),
			"initial_tasks": entry.get("mission_tasks", []),
			"on_close":      func() -> void: _mission_builder_overlay = null,
		}
		_mission_builder_overlay = MissionBuilderPanel.open(planet_cont, ctx, func(tasks: Array, repeat: float) -> void:
			_mission_builder_overlay = null

			entry["mission_tasks"] = tasks
			entry["repeat_cycle"]  = repeat
			_sp_apply_mission_to_entry(entry, tasks)
			# Go straight to preparing
			var used: int = _sp_cargo_used(entry)
			var launch_cost: int = _sp_launch_cost(entry.get("ship_type", "shuttle"), used)
			if not GameState.spend_credits(float(launch_cost)):
				return
			var src_pp := GameState.get_planet(pp.planet_seed)
			if src_pp != null:
				for res_id2: String in entry.get("cargo", {}):
					GameState.global_resources[res_id2] = maxf(0.0, GameState.global_resources.get(res_id2, 0.0) - float(entry["cargo"][res_id2]))
			entry["phase"] = "preparing"
			entry["effective_duration"] = 20.0
			entry.erase("cooldown_only")
			_bar_meta.erase(pm_key)
			if ProductionManager.is_user_paused(pm_key):
				ProductionManager.toggle_user_pause(pm_key)
			rebuild_sp.call()))
	hbox.add_child(btn)

## Config phase: ship name + type selection.
func _sp_cargo_capacity(ship_type: String) -> int:
	match ship_type:
		"station":      return 60
		"heavy_hauler": return 60
		"hauler":       return 20
		_:              return 5   # shuttle

func _sp_cargo_used(entry: Dictionary) -> int:
	var total := 0
	for res_id: String in entry.get("cargo", {}):
		var rd: ResourceData = GameState.known_resources.get(res_id, null)
		if rd != null:
			total += (rd.rarity + rd.tier - 1) * int(entry["cargo"][res_id])
	return total

func _sp_launch_cost(ship_type: String, cargo_weight: int) -> int:
	match ship_type:
		"station":      return 5000
		"heavy_hauler": return 2500 + cargo_weight * 5
		"hauler":       return 800 + cargo_weight * 8
		_:              return 200 + cargo_weight * 12  # shuttle

func _sp_build_config(_card: PanelContainer, stack: Control, left_vbox: VBoxContainer,
		_hbox: HBoxContainer, _def: BuildingDef, pm_key: String, pp: PlanetProgress,
		_poi: POIData, entry: Dictionary, rebuild_sp: Callable) -> void:

	# Station limit — one per planet level (PlanetProgress.max_orbital_districts)
	var station_count: int = 0
	for s: ShipData in ShipManager.ships_for(pp.planet_seed):
		if s.ship_type == "station":
			station_count += 1
	var station_locked: bool = station_count >= pp.max_orbital_districts
	if station_locked and entry.get("ship_type", "shuttle") == "station":
		entry["ship_type"] = "shuttle"

	# Config height: title + name + type + cargo header + one grid row (56px) + bottom row
	stack.custom_minimum_size = Vector2(0, 230)
	left_vbox.add_theme_constant_override("separation", 4)

	var sub := Label.new()
	sub.text = "Mission Configuration"
	_apply_orbitron(sub, 7)
	sub.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.60))
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(sub)

	# ── Name row ────────────────────────────────────────────────────────────
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 6)
	left_vbox.add_child(name_row)

	var name_hint := Label.new()
	name_hint.text = "Name"
	_apply_orbitron(name_hint, 7)
	name_hint.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.70))
	name_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_hint.custom_minimum_size = Vector2(32, 0)
	name_row.add_child(name_hint)

	var name_edit := LineEdit.new()
	name_edit.text = entry.get("ship_name", _sp_next_ship_name(pp.planet_seed))
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.add_theme_font_size_override("font_size", 9)
	name_edit.add_theme_color_override("font_color", UIStyle.color(&"text_bright"))
	name_edit.text_changed.connect(func(t: String) -> void: entry["ship_name"] = t)
	name_row.add_child(name_edit)

	# ── Type row ─────────────────────────────────────────────────────────────
	var type_row := HBoxContainer.new()
	type_row.add_theme_constant_override("separation", 5)
	left_vbox.add_child(type_row)

	var type_hint := Label.new()
	type_hint.text = "Type"
	_apply_orbitron(type_hint, 7)
	type_hint.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.70))
	type_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	type_hint.custom_minimum_size = Vector2(32, 0)
	type_row.add_child(type_hint)

	const SP_SHIP_LABELS: Dictionary = {
		"shuttle": "Shuttle", "hauler": "Hauler",
		"heavy_hauler": "Heavy", "station": "Station",
	}
	for ttype in ["shuttle", "hauler", "heavy_hauler", "station"]:
		var is_sel: bool = (entry.get("ship_type", "shuttle") == ttype)
		var is_locked: bool = (ttype == "station" and station_locked)
		var tb := IconButton.create_text(String(SP_SHIP_LABELS.get(ttype, ttype.capitalize())).to_upper(),
			IconButton.Variant.NEUTRAL if is_sel else IconButton.Variant.DEFAULT)   # selected = Neutral
		tb.min_size = Vector2(54, 26)
		tb.disabled = is_locked
		if not is_locked:
			tb.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
			tb.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		var cap_t: String = ttype
		tb.pressed.connect(func() -> void:
			entry["ship_type"] = cap_t
			entry.erase("cargo")  # reset cargo when type changes (capacity differs)
			rebuild_sp.call())
		type_row.add_child(tb)

	if station_locked:
		var lock_lbl := Label.new()
		lock_lbl.text = " (limit 1)"
		_apply_orbitron(lock_lbl, 6)
		lock_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"bad"), 0.70))
		lock_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		type_row.add_child(lock_lbl)

	# ── Station vs Shuttle split ──────────────────────────────────────────────
	var is_station_type: bool = entry.get("ship_type", "shuttle") == "station"

	var sep := HSeparator.new()
	left_vbox.add_child(sep)

	if is_station_type:
		var no_cargo_lbl := Label.new()
		no_cargo_lbl.text = "No cargo: station is too heavy"
		_apply_orbitron(no_cargo_lbl, 6)
		no_cargo_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.55))
		no_cargo_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		left_vbox.add_child(no_cargo_lbl)

	# ── Shuttle: mission summary + Plan Mission button ────────────────────────
	if not is_station_type:
		var orbit_stations: Array[ShipData] = []
		for s: ShipData in ShipManager.ships_for(pp.planet_seed):
			if s.ship_type == "station":
				orbit_stations.append(s)

		# Show current mission summary if tasks were already planned
		var mission_tasks: Array = entry.get("mission_tasks", [])
		if not mission_tasks.is_empty():
			var sum_lbl := Label.new()
			sum_lbl.text = "%d step mission planned" % mission_tasks.size()
			_apply_orbitron(sum_lbl, 7)
			sum_lbl.add_theme_color_override("font_color", UIStyle.color(&"good"))
			sum_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			left_vbox.add_child(sum_lbl)
		else:
			var hint_lbl := Label.new()
			hint_lbl.text = "No mission: plan one below"
			_apply_orbitron(hint_lbl, 6)
			hint_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.70))
			hint_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			left_vbox.add_child(hint_lbl)

		var plan_btn := IconButton.create("PLAN MISSION" if mission_tasks.is_empty() else "EDIT MISSION", "map")
		plan_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		plan_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		plan_btn.pressed.connect(func() -> void:
			var planet_cont: Control = planet_renderer.get_parent()
			var ctx := {
				"planet_seed": pp.planet_seed,
				"pp": pp,
				"font": _orbitron,
				"entry": entry,
				"ships": ShipManager.ships_for(pp.planet_seed),
			}
			if not mission_tasks.is_empty():
				ctx["initial_tasks"] = mission_tasks.duplicate(true)
			MissionBuilderPanel.open(planet_cont, ctx, func(tasks: Array, repeat: float) -> void:
				entry["mission_tasks"] = tasks
				entry["repeat_cycle"]  = repeat
				_sp_apply_mission_to_entry(entry, tasks)
				rebuild_sp.call()))
		left_vbox.add_child(plan_btn)

	# ── Bottom row: cost / Cancel / Start Prep ──────────────────────────────
	var used: int   = _sp_cargo_used(entry)
	var launch_cost: int = _sp_launch_cost(entry.get("ship_type", "shuttle"), used)
	var has_mission: bool = is_station_type or not entry.get("mission_tasks", []).is_empty()
	var can_afford: bool  = GameState.credits >= launch_cost and has_mission

	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 6)
	left_vbox.add_child(bottom_row)

	var cost_lbl := Label.new()
	cost_lbl.text = "%d credits" % launch_cost
	_apply_orbitron(cost_lbl, 7)
	cost_lbl.add_theme_color_override("font_color",
		UIStyle.color(&"neutral_stroke") if can_afford else UIStyle.color(&"bad"))
	cost_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_row.add_child(cost_lbl)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_row.add_child(spacer)

	var cancel_btn := IconButton.create_text("CANCEL")
	cancel_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	cancel_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	cancel_btn.pressed.connect(func() -> void:
		entry["phase"] = "idle"
		entry.erase("cargo")
		entry.erase("mission_tasks")
		_bar_meta.erase(pm_key)
		rebuild_sp.call())
	bottom_row.add_child(cancel_btn)

	var confirm_btn := IconButton.create_text("START PREP", IconButton.Variant.POSITIVE)
	confirm_btn.disabled = not can_afford
	confirm_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	confirm_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	confirm_btn.pressed.connect(func() -> void:
		if not GameState.spend_credits(float(launch_cost)):
			return
		# Deduct cargo from planet storage upfront
		var src_pp2 := GameState.get_planet(pp.planet_seed)
		if src_pp2 != null:
			for res_id2: String in entry.get("cargo", {}):
				GameState.global_resources[res_id2] = maxf(0.0,
					GameState.global_resources.get(res_id2, 0.0) - float(entry["cargo"][res_id2]))
		entry["phase"] = "preparing"
		entry["effective_duration"] = 20.0
		entry.erase("cooldown_only")
		_bar_meta.erase(pm_key)
		if ProductionManager.is_user_paused(pm_key):
			ProductionManager.toggle_user_pause(pm_key)
		rebuild_sp.call())
	bottom_row.add_child(confirm_btn)

## Progress bar view — used for both "preparing" and "cooldown" phases.
func _sp_build_progress(left_vbox: VBoxContainer, hbox: HBoxContainer,
		_pm_key: String, pp: PlanetProgress, entry: Dictionary,
		label_text: String, lbl_color: Color, rebuild_sp: Callable) -> void:
	var ship_desc: String = entry.get("ship_name", "")
	if ship_desc == "":
		ship_desc = label_text
	else:
		ship_desc = label_text + "  " + ship_desc

	var status := Label.new()
	status.text = ship_desc
	_apply_orbitron(status, 8)
	status.add_theme_color_override("font_color", lbl_color)
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(status)

	# Queue display
	var queue: Array = entry.get("mission_queue", [])
	if not queue.is_empty():
		var q_lbl := Label.new()
		q_lbl.text = "Queue: %d" % queue.size()
		_apply_orbitron(q_lbl, 7)
		q_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text"), 0.75))
		q_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		left_vbox.add_child(q_lbl)
		for i: int in mini(queue.size(), 2):
			var qi: Dictionary = queue[i]
			var qi_lbl := Label.new()
			qi_lbl.text = "  %d. %s" % [i + 1, qi.get("ship_name", "–")]
			_apply_orbitron(qi_lbl, 6)
			qi_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_subtle"), 0.60))
			qi_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			left_vbox.add_child(qi_lbl)

	# Queue Mission button
	var q_btn := IconButton.create("QUEUE MISSION", "rocket", IconButton.Variant.NEUTRAL)
	q_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	q_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	var cap_pp := pp; var cap_entry := entry; var cap_rebuild := rebuild_sp
	q_btn.pressed.connect(func() -> void:
		if _mission_builder_overlay != null and is_instance_valid(_mission_builder_overlay):
			_mission_builder_overlay.queue_free()
			_mission_builder_overlay = null
			return
		var qe: Dictionary = {"ship_name": _sp_next_ship_name(cap_pp.planet_seed), "ship_type": "shuttle"}
		var planet_cont: Control = planet_renderer.get_parent()
		var qctx := {
			"planet_seed": cap_pp.planet_seed, "pp": cap_pp, "font": _orbitron,
			"entry": qe, "ships": ShipManager.ships_for(cap_pp.planet_seed),
			"default_name": qe["ship_name"],
			"on_close": func() -> void: _mission_builder_overlay = null,
		}
		_mission_builder_overlay = MissionBuilderPanel.open(planet_cont, qctx, func(tasks: Array, repeat: float) -> void:
			_mission_builder_overlay = null
			var mq: Array = cap_entry.get("mission_queue", [])
			mq.append({
				"ship_name": qe.get("ship_name", ""),
				"ship_type": qe.get("ship_type", "shuttle"),
				"mission_tasks": tasks,
				"repeat_cycle": repeat,
			})
			cap_entry["mission_queue"] = mq
			cap_rebuild.call()))
	hbox.add_child(q_btn)

## Launch-ready phase: prominent Launch button.
func _sp_build_launch_ready(left_vbox: VBoxContainer, hbox: HBoxContainer,
		_def: BuildingDef, pm_key: String, pp: PlanetProgress,
		poi: POIData, entry: Dictionary, rebuild_sp: Callable) -> void:
	var ship_name: String = entry.get("ship_name", "Shuttle")
	var status := Label.new()
	status.text = ship_name + "  //  ready"
	_apply_orbitron(status, 8)
	status.add_theme_color_override("font_color", Color(UIStyle.color(&"good"), 0.90))
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(status)

	var btn := IconButton.create("LAUNCH", "rocket", IconButton.Variant.POSITIVE)
	btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))

	var cap_pp := pp; var cap_poi := poi; var cap_entry := entry
	btn.pressed.connect(func() -> void:
		btn.label_text = "LAUNCHING…"
		btn.disabled = true
		cap_pp.has_spaceport = true
		cap_entry["cooldown_only"] = true
		cap_entry["phase"] = "cooldown"
		cap_entry.erase("effective_duration")
		_bar_meta.erase(pm_key)  # erase before toggle so signal handler ignores this key
		if ProductionManager.is_user_paused(pm_key):
			ProductionManager.toggle_user_pause(pm_key)
		rebuild_sp.call()
		_play_rocket_animation(cap_pp.planet_seed, cap_poi, func() -> void: pass,
			pm_key,
			cap_entry.get("ship_name", "Pioneer"),
			cap_entry.get("ship_type", "shuttle"),
			cap_entry.get("cargo", {}),
			cap_entry.get("destination_ship_id", ""),
			cap_entry.get("transfer_dir", ""),
			cap_entry.get("transfer_resource", ""),
			cap_entry.get("transfer_amount", 0),
			cap_entry.get("auto_land", false),
			cap_entry.get("mission_tasks", [])))

	hbox.add_child(btn)

## Cargo resource selector popup — floating panel over the container.
func _sp_show_cargo_popup(entry: Dictionary, _pp: PlanetProgress,
		capacity: int, rebuild_sp: Callable) -> void:
	var container: Control = planet_renderer.get_parent()

	# Full-screen overlay
	var overlay := Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 60
	container.add_child(overlay)

	var close_popup := func() -> void:
		overlay.queue_free()
		rebuild_sp.call()

	# Dim backdrop
	var dim := Control.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.draw.connect(func() -> void:
		dim.draw_rect(Rect2(Vector2.ZERO, dim.size), Color(0, 0, 0, 0.55)))
	dim.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			close_popup.call())
	overlay.add_child(dim)

	# Popup panel
	var panel := PanelContainer.new()
	panel.z_index = 1
	panel.theme_type_variation = &"PopupCard"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	# Center in overlay
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(260, 0)
	overlay.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left",  10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top",    8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 5)
	margin.add_child(vbox)

	# Header
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	vbox.add_child(hdr)

	var hdr_lbl := Label.new()
	hdr_lbl.text = "Add Cargo"
	_apply_orbitron(hdr_lbl, 9)
	hdr_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	hdr_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.add_child(hdr_lbl)

	var used_now := _sp_cargo_used(entry)
	var cap_lbl2 := Label.new()
	cap_lbl2.text = "%d/%d" % [used_now, capacity]
	_apply_orbitron(cap_lbl2, 7)
	cap_lbl2.add_theme_color_override("font_color",
		UIStyle.color(&"good") if used_now <= capacity else UIStyle.color(&"bad"))
	cap_lbl2.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.add_child(cap_lbl2)

	vbox.add_child(HSeparator.new())

	# ── Build resource list ───────────────────────────────────────────────────
	var available_res2: Array[String] = []
	for res_id: String in GameState.global_resources:
		if GameState.global_resources.get(res_id, 0.0) >= 1.0 and GameState.known_resources.has(res_id):
			available_res2.append(res_id)
	available_res2.sort()

	if available_res2.is_empty():
		var no_res := Label.new()
		no_res.text = "No resources in storage"
		_apply_orbitron(no_res, 7)
		no_res.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.65))
		no_res.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(no_res)
	else:
		# ── Dropdown ─────────────────────────────────────────────────────────
		var dropdown := OptionButton.new()
		dropdown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(dropdown)

		for res_id: String in available_res2:
			var rd: ResourceData = GameState.known_resources[res_id]
			var avail_amt: int = int(GameState.global_resources.get(res_id, 0.0))
			var wt: int = rd.rarity + rd.tier - 1
			dropdown.add_item("%s  (stk:%d  %dw)" % [rd.unique_name, avail_amt, wt])

		# ── Slider row ───────────────────────────────────────────────────────
		var slider_row := HBoxContainer.new()
		slider_row.add_theme_constant_override("separation", 8)
		vbox.add_child(slider_row)

		var slider := HSlider.new()
		slider.min_value = 1
		slider.max_value = 1
		slider.step      = 1
		slider.value     = 1
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider_row.add_child(slider)

		var amt_lbl3 := Label.new()
		amt_lbl3.text = "1"
		_apply_orbitron(amt_lbl3, 9)
		amt_lbl3.custom_minimum_size = Vector2(28, 0)
		amt_lbl3.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		amt_lbl3.add_theme_color_override("font_color", UIStyle.color(&"text_bright"))
		amt_lbl3.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slider_row.add_child(amt_lbl3)

		# Info label: stock + weight per unit
		var info_lbl := Label.new()
		info_lbl.text = ""
		_apply_orbitron(info_lbl, 6)
		info_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.65))
		info_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(info_lbl)

		# Shared state for callbacks
		var sel_res_id: Array[String] = [available_res2[0]]

		var update_slider := func() -> void:
			var rid: String = sel_res_id[0]
			var rd2: ResourceData = GameState.known_resources.get(rid, null)
			if rd2 == null: return
			var avail2: int  = int(GameState.global_resources.get(rid, 0.0))
			var wt2: int     = rd2.rarity + rd2.tier - 1
			var cur_used2: int = _sp_cargo_used(entry)
			var free_weight: int = capacity - cur_used2
			var max_by_weight: int = free_weight / max(wt2, 1)
			var max_amt: int = min(avail2, max_by_weight)
			slider.max_value = max(max_amt, 1)
			slider.value     = clamp(slider.value, 1, slider.max_value)
			amt_lbl3.text = str(int(slider.value))
			info_lbl.text = "stock: %d  |  %dw/unit  |  fits: %d" % [avail2, wt2, max_amt]
			slider.editable = max_amt >= 1

		dropdown.item_selected.connect(func(idx: int) -> void:
			sel_res_id[0] = available_res2[idx]
			update_slider.call())

		slider.value_changed.connect(func(_v: float) -> void:
			amt_lbl3.text = str(int(slider.value)))

		update_slider.call()

		vbox.add_child(HSeparator.new())

		# ── Add button ────────────────────────────────────────────────────────
		var add_btn2 := IconButton.create_text("ADD TO CARGO", IconButton.Variant.POSITIVE)
		add_btn2.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		add_btn2.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		add_btn2.pressed.connect(func() -> void:
			var rid2: String = sel_res_id[0]
			var amt2: int    = int(slider.value)
			if not entry.has("cargo"): entry["cargo"] = {}
			entry["cargo"][rid2] = entry["cargo"].get(rid2, 0) + amt2
			close_popup.call())
		vbox.add_child(add_btn2)

## Pick-up resource selector popup — picks what the shuttle should collect from the station.
func _sp_show_pickup_popup(entry: Dictionary, _pp: PlanetProgress, rebuild_sp: Callable) -> void:
	var container: Control = planet_renderer.get_parent()
	var overlay := Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.z_index = 60
	container.add_child(overlay)
	var close_popup := func() -> void:
		overlay.queue_free()
		rebuild_sp.call()
	var dim := Control.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.draw.connect(func() -> void:
		dim.draw_rect(Rect2(Vector2.ZERO, dim.size), Color(0, 0, 0, 0.55)))
	dim.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			close_popup.call())
	overlay.add_child(dim)
	var panel := PanelContainer.new()
	panel.z_index = 1
	panel.theme_type_variation = &"PopupCard"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(240, 0)
	overlay.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left",  10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top",    8)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)
	var hdr_lbl := Label.new()
	hdr_lbl.text = "Pick Up From Station"
	_apply_orbitron(hdr_lbl, 9)
	hdr_lbl.add_theme_color_override("font_color", UIStyle.color(&"good"))
	hdr_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(hdr_lbl)
	vbox.add_child(HSeparator.new())
	# Resource list — show all known resources
	var all_res: Array[String] = []
	for res_id: String in GameState.known_resources:
		all_res.append(res_id)
	all_res.sort()
	if all_res.is_empty():
		var no_lbl := Label.new()
		no_lbl.text = "No known resources"
		_apply_orbitron(no_lbl, 7)
		no_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.65))
		no_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vbox.add_child(no_lbl)
	else:
		var dropdown := OptionButton.new()
		dropdown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(dropdown)
		for res_id: String in all_res:
			var rd: ResourceData = GameState.known_resources[res_id]
			dropdown.add_item(rd.unique_name)
		var sel_res: Array[String] = [all_res[0]]
		var cur_res: String = entry.get("transfer_resource", "")
		if cur_res != "" and cur_res in all_res:
			dropdown.selected = all_res.find(cur_res)
			sel_res[0] = cur_res
		var slider_row := HBoxContainer.new()
		slider_row.add_theme_constant_override("separation", 8)
		vbox.add_child(slider_row)
		var slider := HSlider.new()
		slider.min_value = 1
		slider.max_value = _sp_cargo_capacity("shuttle")
		slider.step = 1
		slider.value = entry.get("transfer_amount", _sp_cargo_capacity("shuttle"))
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider_row.add_child(slider)
		var amt_lbl := Label.new()
		amt_lbl.text = str(int(slider.value))
		_apply_orbitron(amt_lbl, 9)
		amt_lbl.custom_minimum_size = Vector2(28, 0)
		amt_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		amt_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_bright"))
		amt_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slider_row.add_child(amt_lbl)
		slider.value_changed.connect(func(v: float) -> void: amt_lbl.text = str(int(v)))
		dropdown.item_selected.connect(func(idx: int) -> void: sel_res[0] = all_res[idx])
		var confirm_btn := IconButton.create_text("SET PICK-UP", IconButton.Variant.POSITIVE)
		confirm_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		confirm_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		confirm_btn.pressed.connect(func() -> void:
			entry["transfer_resource"] = sel_res[0]
			entry["transfer_amount"]   = int(slider.value)
			close_popup.call())
		vbox.add_child(confirm_btn)

## Empty slot card — shows "+" and opens a build dropdown on click.
func _build_slot_card(poi: POIData, planet: PlanetData, pp: PlanetProgress,
		root: VBoxContainer, slot_idx: int) -> PanelContainer:
	# a faded ListItem; full strength on hover
	var card := ListItem.create(Narrative.ui("course.empty_slot"), "new", "", [], Narrative.ui("course.click_build"))
	card.set_meta("is_slot_card", true)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.modulate.a = 0.55
	card.mouse_entered.connect(func() -> void:
		AudioManager.play("hover")
		CursorManager.set_state(CursorManager.State.POINTER)
		card.modulate.a = 1.0)
	card.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		card.modulate.a = 0.55)
	card.pressed.connect(func() -> void:
		if ColonyTutorial.is_simulation() and (slot_idx != 0 \
				or not ColonyTutorial.course_build_site(planet, poi)):
			return
		AudioManager.play("click")
		_toggle_slot_dropdown(card, poi, planet, pp, root, slot_idx))
	if ColonyTutorial.is_simulation() and slot_idx == 0 and ColonyTutorial.course_build_site(planet, poi):
		_start_tut_node_pulse(card)
	return card

## Open building picker: its arguments and what made its rows enabled, so it
## can rebuild itself when resources arrive (no close / reopen needed).
var _slot_dd_args: Array = []
var _slot_dd_sig: String = ""
var _slot_dd_poll: float = 0.0
var _slot_dd_keep_scroll: int = 0
var _slot_dd_rebuilding := false   # a rebuild in place: no entrance
## Which picker rows are affordable right now (credits + free population).
func _slot_dd_signature() -> String:
	if _slot_dd_args.size() < 4:
		return ""
	var poi: POIData = _slot_dd_args[1]
	var planet: PlanetData = _slot_dd_args[2]
	var pp: PlanetProgress = _slot_dd_args[3]
	var free_pop := Economy.free_population(planet, pp)
	var sig := ""
	for def: BuildingDef in BuildingDef.for_poi_and_planet(poi.build_poi_type(), planet.planet_type, poi.is_orbital(), false, planet.seed):
		# payable and housed are separate bits: with population short, a row
		# that became affordable must still rebuild (playtest 30.10)
		sig += "1" if Economy.can_pay(Economy.building_full_cost(pp, def, poi.label)) else "0"
		sig += "p" if free_pop >= def.pop_use() else "-"
	return sig

## Called from _process: rebuilds an open picker when a row's state changed.
func _poll_slot_dropdown(delta: float) -> void:
	if _active_slot_dropdown == null or not is_instance_valid(_active_slot_dropdown):
		return
	_slot_dd_poll += delta
	if _slot_dd_poll < 0.25:
		return
	_slot_dd_poll = 0.0
	var sig := _slot_dd_signature()
	if sig == _slot_dd_sig:
		return
	var args := _slot_dd_args.duplicate()
	if not is_instance_valid(args[0]):
		return
	var sc := _active_slot_dropdown.get_child(0) as ScrollContainer
	_slot_dd_keep_scroll = sc.scroll_vertical if sc != null else 0   # rebuilt list keeps its place
	if is_instance_valid(_dd_layer):
		_dd_layer.queue_free()
	_dd_layer = null
	_active_slot_dropdown = null
	_slot_dd_rebuilding = true
	_toggle_slot_dropdown(args[0], args[1], args[2], args[3], args[4], args[5])

func _toggle_slot_dropdown(card: PanelContainer, poi: POIData, planet: PlanetData,
		pp: PlanetProgress, root: VBoxContainer, _slot_idx: int) -> void:
	# Toggle off if already open for this slot
	if _active_slot_dropdown != null and is_instance_valid(_active_slot_dropdown):
		var prev_card = _active_slot_dropdown.get_meta("slot_card", null)
		_active_slot_dropdown.queue_free()
		_active_slot_dropdown = null
		if prev_card == card:
			# Tutorial: restore slot card highlight when dropdown is closed
			var card_bid := TutorialManager.get_action_building_target()
			if card_bid != "" and is_instance_valid(card):
				_tut_highlight_node = card as Control
				_start_tut_node_pulse(_tut_highlight_node)
			return

	var buildable := BuildingDef.for_poi_and_planet(poi.build_poi_type(), current_data.planet_type, poi.is_orbital(), false, current_data.seed)
	if buildable.is_empty():
		return
	_slot_dd_args = [card, poi, planet, pp, root, _slot_idx]
	_slot_dd_sig = _slot_dd_signature()

	var slots_free: int = pp.district_slots(poi) - pp.slots_used_in_district(poi.label)

	# ── CanvasLayer overlay — always renders above game UI ───────────
	if _dd_layer == null or not is_instance_valid(_dd_layer):
		_dd_layer = CanvasLayer.new()
		_dd_layer.layer = 120   # above HUD (100) but below tooltip (150)
		add_child(_dd_layer)

	var outer := PanelContainer.new()
	outer.set_meta("slot_card", card)
	outer.theme_type_variation = &"TooltipPanel"

	# long lists scroll inside the space left on screen (sized once laid out, below)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)

	for def: BuildingDef in buildable:
		var allowed := ColonyTutorial.build_limit(planet, poi, def.building_id) > 0
		var inspecting := ColonyTutorial.is_simulation() and ColonyTutorial.acknowledged() \
			and ColonyTutorial.step() == "bureau_need" and poi.is_city() and def.building_id == "archaeology_bureau"
		if not allowed and not ColonyTutorial.is_simulation():
			continue
		if def.min_planet_lv > pp.level:
			continue
		if def.planet_limit_reached(pp):
			continue   # unique on the planet (Spaceport …) and already built
		var full_cost := Economy.building_full_cost(pp, def, poi.label)
		var can_afford: bool = Economy.can_pay(full_cost)
		var has_slots:  bool = slots_free >= def.slot_cost
		
		var at_limit: bool = false
		if def.max_per_district > 0:
			var count_in_dist := 0
			for e in pp.buildings:
				if e.get("district_id", "") == poi.label and e.get("building_id", "") == def.building_id:
					count_in_dist += 1
			if count_in_dist >= def.max_per_district:
				at_limit = true
				
		var site_reason := def.site_block_reason(poi, current_data)
		if site_reason != "":
			continue   # site-only buildings show up only where the site allows them
		var pop_need := def.pop_use()
		var has_pop: bool = Economy.free_population(planet, pp) >= pop_need
		var known: bool = def.minerals_known()
		var facility_block := def.facility_build_block(pp, poi)
		var enabled: bool = allowed and can_afford and has_slots and not at_limit and known and facility_block.is_empty()

		var reason := ""
		if not facility_block.is_empty(): reason = facility_block
		elif not known: reason = "Needs a mineral you haven't found yet. A Production district or mine finds this world's minerals."
		elif site_reason != "": reason = site_reason
		elif at_limit: reason = "Limit reached"
		elif not has_slots: reason = "No free slots"
		elif not can_afford: reason = Economy.cost_block(full_cost)
		elif not has_pop: reason = "Population will exceed housing: output drops until you build more homes."

		# a row like the Add District list (playtest 31.10): icon, name, cost on
		# the right; its tip ends with what it makes (cycle beside) and the cost
		var preview_entry := {"amount": 1, "district_id": poi.label, "building_id": def.building_id}
		var row_label := def.localized_name().to_upper()
		if def.is_wonder:
			row_label += "  //  T4 WONDER"
		elif def.is_moon_only():
			row_label += "  //  MOON ONLY"
		var row_panel := IconButton.create(row_label, _building_icon(def))
		row_panel.counter_items = _cost_items(full_cost, pop_need)
		row_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row_panel.disabled = not enabled or inspecting
		row_panel.set_meta("building_id", def.building_id)
		list.add_child(row_panel)
		if inspecting:
			var border := row_panel.get_theme_stylebox("disabled").duplicate() as StyleBoxFlat
			border.set_border_width_all(2)
			border.border_color = Color(1.0, 0.80, 0.28)
			row_panel.add_theme_stylebox_override("disabled", border)
		elif ColonyTutorial.is_simulation() and allowed:
			_start_tut_node_pulse(row_panel)

		var cap_poi    := poi
		var cap_def    := def
		var cap_planet := planet
		var tip_title := def.display_name + (" (Moon only)" if def.is_moon_only() else "")

		# Force Buy (research): short only of tradeable materials → buy them and
		# build in one go with F while hovering the row
		var can_force := not inspecting and not enabled and not can_afford and has_slots and not at_limit and known \
			and facility_block.is_empty() and Trade.has_force_buy()
		if can_force and Trade.force_buy_cost(full_cost) >= INF:
			can_force = false
		# reasons that don't change while the list is open; slots, cost and
		# housing are re-read by the tip (playtest 07.11)
		var static_reason := reason if (not known or site_reason != "" or at_limit) else ""
		var ctx := {"title": tip_title, "def": def, "poi": poi, "planet": planet, "pp": pp,
			"reason": reason, "static_reason": static_reason, "enabled": enabled, "force": can_force, "entry": preview_entry, "pop": pop_need,
			"row": row_panel}
		# Force Buy by a click on the row too (playtest 12.11: only F while
		# hovering, which nobody found); F still works
		var force_now := func() -> bool:
			return can_force and Trade.force_buy_cost(Economy.building_full_cost(pp, cap_def, cap_poi.label, 1)) <= GameState.credits \
				and cap_def.facility_build_block(pp, cap_poi).is_empty() \
				and Economy.free_population(cap_planet, pp) >= cap_def.pop_use()   # never buy for a build that can't go up
		if static_reason == "" and not inspecting:
			_live_enable(row_panel, func() -> bool: return bool(_live_build_reason(ctx)[1]) or bool(force_now.call()))
		row_panel.mouse_entered.connect(func() -> void:
			AudioManager.play("hover")
			if not row_panel.disabled and not _is_at_edge():
				CursorManager.set_state(CursorManager.State.POINTER)
			if can_force:
				_force_row = {"poi": cap_poi, "planet": cap_planet, "def": cap_def, "overlay": outer}
			_build_tip_ctx = ctx
			_build_tip_key = ""
			_show_build_row_tip()
			if inspecting:
				ColonyTutorial.inspect_tip("bureau", true))
		row_panel.mouse_exited.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.NORMAL)
			_force_row = {}
			_build_tip_ctx = {}
			TooltipManager.hide_tip()
			if inspecting:
				ColonyTutorial.inspect_tip("bureau", false))

		var cap_overlay := outer
		if static_reason == "" and not inspecting:
			row_panel.pressed.connect(func() -> void:
				if not bool(_live_build_reason(ctx)[1]):
					if bool(force_now.call()):
						_force_row = {"poi": cap_poi, "planet": cap_planet, "def": cap_def, "overlay": cap_overlay}
						_try_force_buy()
					return
				if cap_def.is_wonder:
					_begin_wonder_placement(cap_def, cap_poi, cap_planet)
					return
				if _buy_buildings(cap_poi, cap_planet, cap_def, _bulk_n(pp, cap_def, cap_poi)) > 0:
					if is_instance_valid(cap_overlay):
						cap_overlay.queue_free()
					_active_slot_dropdown = null
					_build_district_panel(cap_poi, cap_planet))

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			if is_instance_valid(_dd_layer):
				_dd_layer.queue_free()
				_dd_layer = null
			_active_slot_dropdown = null
			# Tutorial: restore slot card highlight when dropdown is closed
			var card_bid := TutorialManager.get_action_building_target()
			if card_bid != "" and is_instance_valid(card):
				_tut_highlight_node = card as Control
				_start_tut_node_pulse(_tut_highlight_node)
	)
	_dd_layer.add_child(bg)
	_dd_layer.add_child(outer)
	# the buildings come in one by one, top to bottom (not when it only rebuilt)
	if not _slot_dd_rebuilding:
		RowReveal.play(list, 1.0, true)
	_slot_dd_rebuilding = false
	# CanvasLayer children use screen-space coordinates directly
	await get_tree().process_frame
	if not is_instance_valid(outer):
		return
	var card_rect := card.get_global_rect()
	var vp_h := get_viewport().get_visible_rect().size.y
	var list_h := list.get_combined_minimum_size().y
	var chrome := outer.get_combined_minimum_size().y - scroll.get_combined_minimum_size().y
	var below := vp_h - card_rect.end.y - 8.0 - chrome
	var above := card_rect.position.y - 8.0 - chrome
	# open downwards; upwards only when that fits much more of the list
	var up := list_h > below and above > below * 1.5
	var view_h := minf(list_h, above if up else below)
	scroll.custom_minimum_size = Vector2(0, view_h)
	outer.custom_minimum_size = Vector2(card_rect.size.x, 0)
	outer.reset_size()
	outer.position = Vector2(card_rect.position.x,
		card_rect.position.y - outer.size.y if up else card_rect.end.y)
	scroll.scroll_vertical = _slot_dd_keep_scroll
	_slot_dd_keep_scroll = 0
	_active_slot_dropdown = outer
	# Tutorial: highlight target building row and disable all others
	var tut_bid := TutorialManager.get_action_building_target()
	if tut_bid != "":
		for row in list.get_children():
			if not row.has_meta("building_id"): continue
			if row.get_meta("building_id") == tut_bid:
				_tut_highlight_node = row as Control
				_start_tut_node_pulse(_tut_highlight_node)
			else:
				row.set_meta("tut_disabled", true)
				row.modulate = Color(0.35, 0.35, 0.45, 0.5)

func _toggle_mineral_dropdown(btn: Control, raw_list: Array, target_key: String, current_tgt: String, poi: POIData, planet: PlanetData, entry: Dictionary) -> void:
	if _active_slot_dropdown != null and is_instance_valid(_active_slot_dropdown):
		var prev_btn = _active_slot_dropdown.get_meta("trigger_btn", null)
		_active_slot_dropdown.queue_free()
		_active_slot_dropdown = null
		if prev_btn == btn:
			return

	if _dd_layer == null or not is_instance_valid(_dd_layer):
		_dd_layer = CanvasLayer.new()
		_dd_layer.layer = 120
		add_child(_dd_layer)

	var outer := PanelContainer.new()
	outer.set_meta("trigger_btn", btn)
	outer.theme_type_variation = &"TooltipPanel"

	var tray_h := HBoxContainer.new()
	tray_h.add_theme_constant_override("separation", 6)
	outer.add_child(tray_h)

	for alternative: ResourceData in raw_list:
		var is_current := alternative.resource_id() == current_tgt
		var alt_btn := Button.new()
		alt_btn.focus_mode = Control.FOCUS_NONE
		alt_btn.custom_minimum_size = Vector2(28, 28)
		
		var alt_icon := TextureRect.new()
		alt_icon.texture = MineralIcon.make(alternative.tier, alternative.display_color)
		alt_icon.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		alt_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		alt_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		alt_btn.add_child(alt_icon)
		alt_icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)


		
		if is_current:
			alt_btn.disabled = true
			alt_btn.mouse_default_cursor_shape = Control.CURSOR_ARROW
		else:
			alt_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

		var cap_target_key := target_key
		var cap_alternative := alternative
		var cap_poi := poi
		var cap_planet := planet
		var cap_entry := entry
		var cap_outer := outer
		alt_btn.pressed.connect(func() -> void:
			cap_entry[cap_target_key] = cap_alternative.resource_id()
			if is_instance_valid(cap_outer):
				cap_outer.queue_free()
			_active_slot_dropdown = null
			_build_district_panel(cap_poi, cap_planet))
		
		alt_btn.mouse_entered.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.POINTER)
			TooltipManager.show_tip("Switch to:", cap_alternative.unique_name))
		alt_btn.mouse_exited.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.NORMAL)
			TooltipManager.hide_tip())

		UIStyle.style_button(alt_btn, UIStyle.DEFAULT, 8)
		tray_h.add_child(alt_btn)

	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			if is_instance_valid(_dd_layer):
				_dd_layer.queue_free()
				_dd_layer = null
			_active_slot_dropdown = null
	)
	_dd_layer.add_child(bg)
	_dd_layer.add_child(outer)
	RowReveal.play(outer, 1.0, true)   # the minerals come in one by one
	await get_tree().process_frame
	if not is_instance_valid(outer):
		return
	var btn_rect := btn.get_global_rect()
	outer.position = Vector2(btn_rect.position.x, btn_rect.end.y)
	_active_slot_dropdown = outer

## The City as a whole: its Capital District + districts, founding new ones and
## the City level. Opened from a City icon zoomed out or a City card.
var _city_scroll: ScrollContainer = null
var _city_scroll_label := ""

# ── Orbit (a unique City-like hub of Space Stations) ────────────────────────

## Older saves had stations but no Orbit — give them one big enough.
func _migrate_orbit(data: PlanetData) -> void:
	var pp := GameState.get_planet(data.seed)
	var n := Leveling.orbit_stations(data).size()
	if pp.orbit_level < n:
		pp.orbit_level = clampi(n, 1, Leveling.max_orbit_level())
		pp.recalculate_limits()

## The Orbit in the Cities list — opens its panel (ListItem look).
func _build_orbit_card(data: PlanetData, pp: PlanetProgress) -> PanelContainer:
	var card := ListItem.create("ORBIT", "rocket", "Level %d" % pp.orbit_level, [],
		"Orbit districts  %d / %d" % [Leveling.orbit_districts(data).size(), Leveling.orbit_capacity(pp)])
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	card.mouse_exited.connect(func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	card.pressed.connect(func() -> void:
		AudioManager.play("click")
		_frame_zoom(ZOOM_MIN)
		_build_orbit_panel(data))
	return card

## Orbit card before the first City has landed: greyed, says what comes first.
func _lock_orbit_card(card: PanelContainer, data: PlanetData) -> void:
	(card as ListItem).clickable = false
	card.modulate.a = 0.45
	var why := "Found the first City with INITIATE COLONIZATION first." if GameState.is_scanned(data.seed) \
		else "Scan the surface first, then found the first City."
	card.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Orbit", why))
	card.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())

## Icon for a district type (UIIcons names).
func _district_def_icon(def: DistrictDef) -> String:
	match def.id:
		DistrictDef.Type.CITY:          return "city"
		DistrictDef.Type.GENERATOR:     return "energy"
		DistrictDef.Type.MINING:        return "production"
		DistrictDef.Type.SPACE_STATION: return "rocket"
		DistrictDef.Type.RESIDENTIAL:   return "population"
		DistrictDef.Type.COMMERCIAL:    return "credits"
		DistrictDef.Type.SCIENCE:       return "science"
	return "district"

## The Orbit is offered as a second City type in FOUND CITY — one per planet,
## and only beside a surface City. It shows before it can be founded (greyed,
## with the reason) so players can find it.
func _orbit_option_visible(data: PlanetData) -> bool:
	var pp := GameState.get_planet(data.seed)
	var def := DistrictDef.find(DistrictDef.Type.SPACE_STATION)
	if def == null or not (def.allowed_planet_types.is_empty() or data.planet_type in def.allowed_planet_types):
		return false
	# offered only once Orbital Assembly is researched: before that the card
	# founds a City straight away (its only option)
	return pp.orbit_level == 0 and _city_count(data) > 0 \
		and get_node("/root/SkillTree").is_unlocked("orbital_assembly")

## Why the Orbit can't be founded right now ("" when it can).
func _orbit_found_block(data: PlanetData) -> String:
	var pp := GameState.get_planet(data.seed)
	if not get_node("/root/SkillTree").is_unlocked("orbital_assembly"):
		return "Research Orbital Assembly"
	if not _has_finished_building(pp, "spaceport"):
		return "Build a Spaceport to launch stations"
	if GameState.credits < DistrictDef.placement_cost(DistrictDef.find(DistrictDef.Type.CITY), data):
		return "Not enough credits"
	return ""

## "Orbit" row in the FOUND CITY dropdown.
func _build_orbit_type_row(data: PlanetData, dropdown_ref: Array[Node]) -> Control:
	var cost := DistrictDef.placement_cost(DistrictDef.find(DistrictDef.Type.CITY), data)
	var block := _orbit_found_block(data)
	var btn := IconButton.create("ORBIT", "rocket", IconButton.Variant.DEFAULT)
	btn.counter_items = _cost_items({Economy.CREDITS: cost})
	btn.disabled = block != ""
	var pp := GameState.get_planet(data.seed)
	var orbit_tip := func() -> void:   # re-read while it is up (credits change)
		var block_now := _orbit_found_block(data)
		TooltipManager.show_tip("Orbit", "The world's Central Orbit: one per planet, it takes no City slot. Its Orbit City is the hub of your trade network and makes a Capital's base. It holds Orbit level + 1 support districts (Residential, Commercial, Science, Energy, Production), each +10% to the whole planet; level the Orbit for more.\n\nCost  " \
			+ _cost_bb(cost, 0, data, pp) + ("" if block_now == "" else "\n\n" + _bb("➡ " + block_now, BB_BAD)))
	btn.mouse_entered.connect(func() -> void: TooltipManager.live(orbit_tip))
	btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	btn.pressed.connect(func() -> void:
		if dropdown_ref[0] != null and is_instance_valid(dropdown_ref[0]):
			dropdown_ref[0].queue_free()
			dropdown_ref[0] = null
		TooltipManager.hide_tip()
		if _orbit_found_block(data) != "" or not GameState.spend_credits(cost):
			AudioManager.play("error")
			return
		pp.orbit_level = 1
		pp.recalculate_limits()
		GameState.planet_progress_changed.emit(data.seed)
		_orbit_panel_open = true   # stay in the new Orbit while its first station flies
		_launch_station(data, true))
	return btn

func _has_finished_building(pp: PlanetProgress, building_id: String) -> bool:
	for b: Dictionary in pp.buildings:
		if b.get("building_id", "") == building_id and not b.get("constructing", false):
			return true
	return false

## Launches one Space Station (free when `free` — the Orbit's first).
func _launch_station(data: PlanetData, free := false) -> void:
	var def := DistrictDef.find(DistrictDef.Type.SPACE_STATION)
	if def == null or Leveling.orbit_hub(data) != null:   # one Orbit City per world
		AudioManager.play("error")
		return
	if not free and not GameState.spend_credits(DistrictDef.placement_cost(def, data)):
		AudioManager.play("error")
		return
	_spawn_district(data, def.suggest_name(data), def)

func _build_orbit_panel(planet: PlanetData) -> void:
	_active_district_poi = null
	_city_panel_poi = null
	_orbit_panel_open = true
	_nav_visit(planet, {"orbit": true}, "Orbit")
	var panel_content := $SidePanel/Layout/PanelContent
	var old := panel_content.get_node_or_null("DistrictBuildPanel")
	if old:
		old.name = "__freeing_district__"
		old.queue_free()
		_bar_meta.clear()
	var pp := GameState.get_planet(planet.seed)
	var lv := pp.orbit_level
	var stations := Leveling.orbit_stations(planet)
	var orbit_cap := Leveling.orbit_capacity(pp)
	var orbit_used := Leveling.orbit_districts(planet).size()
	var root := VBoxContainer.new()
	root.name = "DistrictBuildPanel"
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)
	var back := LeftPanel.back_button(planet.planet_name.to_upper())
	back.pressed.connect(func() -> void:
		AudioManager.play("click")
		_build_planet_overview(planet))
	_mount_above_hero(back, root)
	# Hero, like a City's: the Orbit City's name, its level in the caption
	var hub := Leveling.orbit_hub(planet)
	_set_hero("Orbit City - Level %d" % lv, hub.shown_name() if hub != null else "Orbit", [])
	# the details, as rows between two rules (the hero's own rule is the top one)
	var psup: Array[String] = []
	for rid: String in [Economy.CREDITS, Economy.SCIENCE, Economy.POPULATION, Economy.ENERGY, Economy.RAW]:
		var m := Economy.planet_bonus(pp, rid, planet)
		if m > 1.0001:
			psup.append("+%d%% %s" % [roundi((m - 1.0) * 100.0),
				"raw & processed" if rid == Economy.RAW else Economy.display_name(rid)])
	root.add_child(_info_line("Districts", "%d / %d" % [orbit_used, orbit_cap],
		"The Orbit City and its support districts / how many the Orbit's level allows."))
	if not psup.is_empty():
		root.add_child(_info_line("Planet support", " // ".join(psup),
			"What the Orbit's districts add to the whole planet."))
	root.add_child(HSeparator.new())

	var body_scroll := ScrollContainer.new()
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_style_scroll(body_scroll)
	root.add_child(body_scroll)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.add_child(body)
	_poi_overview_cards.clear()
	for st: POIData in stations:
		body.add_child(_build_district_overview_card(st, planet, pp, panel_content, body))
	# each district added here launches one more Orbit district
	var d_hdr := SectionHeader.create("DISTRICTS", "%d/%d" % [orbit_used, orbit_cap])
	body.add_child(d_hdr)
	if orbit_used < orbit_cap:
		body.add_child(_build_add_district_card(planet, true, true))
	else:
		var full := Label.new()
		full.text = "ORBIT FULL  //  LEVEL UP THE ORBIT"
		full.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_apply_orbitron(full, 8)
		full.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
		body.add_child(full)
	body.move_child(d_hdr, 0)

	var sep := HSeparator.new()
	root.add_child(sep)
	root.add_child(_build_orbit_level_row(planet, pp))
	panel_content.add_child(root)

func _build_orbit_level_row(planet: PlanetData, pp: PlanetProgress) -> Button:
	var lv := pp.orbit_level
	var next := lv + 1
	var credits := Leveling.orbit_level_credits(next)
	var at_max := lv >= Leveling.max_orbit_level()
	var btn := IconButton.create("MAX LEVEL" if at_max else "ORBIT LV %d → %d" % [lv, next], "upgrade",
		IconButton.Variant.POSITIVE,
		"%d/%d" % [lv, Leveling.max_orbit_level()] if at_max else "")
	if not at_max:
		btn.counter_items = _cost_items({Economy.CREDITS: credits})
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if pp.orbit_upgrading >= 0.0:
		btn.label_text = "LEVELLING UP…"
		btn.counter_items = PackedStringArray()
		btn.counter = "Lv %d → %d" % [lv, next]
		ProgressFill.attach(btn, UIStyle.color(&"neutral_stroke"),
			func() -> float: return pp.orbit_upgrading if pp.orbit_upgrading >= 0.0 else 1.0, true)
		btn.pressed.connect(func() -> void:
			_ask_cancel_upgrade("Orbit level-up", func() -> String:
				return "%s credits" % Economy.fmt(Settlement.cancel_orbit_level(pp))))
		return btn
	_live_enable(btn, func() -> bool:
		return Leveling.orbit_level_block(planet, pp) == "" and GameState.credits >= credits)
	var orbit_lv_tip := func() -> void:   # re-read while it is up (credits change)
		var tip := "Raise the Orbit to Lv %d:\n%s\n\nCost  %s\n%s" % [next,
			_bb("+1 Orbit district slot (%d → %d)" % [lv + 1, next + 1], Color(0.75, 0.70, 1.0)),
			_cost_bb(credits, 0, planet, pp),
			_bb("Needs every Orbit district placed and built.", BB_DIM)]
		var block_now := Leveling.orbit_level_block(planet, pp)
		if block_now != "":
			tip += "\n\n" + _bb("➡ " + block_now, BB_BAD)
		TooltipManager.show_tip("Orbit level up", tip)
	btn.mouse_entered.connect(func() -> void: TooltipManager.live(orbit_lv_tip))
	btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	btn.pressed.connect(func() -> void:
		TooltipManager.hide_tip()
		if Leveling.orbit_level_block(planet, pp) != "" or not GameState.spend_credits(credits):
			AudioManager.play("error")
			return
		AudioManager.play("level_up")
		pp.orbit_upgrading = 0.0   # ProductionManager finishes it
		GameState.planet_progress_changed.emit(planet.seed)
		_build_orbit_panel(planet))
	return btn

## One "key ……… value" row of a panel list; the value glides when too long
## (MarqueeLabel), `tip` shows on hover.
func _info_line(key: String, value: String, tip: String = "") -> Control:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_STOP if tip != "" else Control.MOUSE_FILTER_IGNORE
	var k := Label.new()
	k.text = key
	k.theme_type_variation = &"SubLabel"
	k.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v := MarqueeLabel.create(value)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(k)
	row.add_child(v)
	if tip != "":
		row.mouse_entered.connect(func() -> void: TooltipManager.show_tip(key, tip))
		row.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	return row

## "+10% housing // +20% Credits" — every Capital support of the City.
func _city_support_summary(planet: PlanetData, pp: PlanetProgress, city: POIData) -> String:
	var parts: Array[String] = []
	var shown := {}
	for id: String in [Economy.POPULATION, Economy.CREDITS, Economy.SCIENCE, Economy.ENERGY, Economy.RAW]:
		var m := Economy.city_support(pp, city.label, id, planet)
		if m > 1.0001 and not shown.has(id):
			shown[id] = true
			parts.append("+%d%% %s" % [roundi((m - 1.0) * 100.0), PlanetTags.resource_label(id)])
	return " // ".join(parts)

## Hero tag with the City's Capital supports (§7.2): per resource, what its
## districts and buildings make, the support on top, and the City's result.
## Empty when the City has no support building.
func _city_support_tag(planet: PlanetData, pp: PlanetProgress, city: POIData) -> Array:
	var rows := ProductionManager.city_support_breakdown(pp, planet, city)
	var lines: Array[String] = []
	var best := 0.0
	for id: String in rows:
		var before: float = rows[id][0]
		var mult: float = rows[id][1]
		if mult <= 1.0001:
			continue
		best = maxf(best, mult - 1.0)
		var unit := "" if id == Economy.ENERGY or id == Economy.POPULATION else " per cycle"
		lines.append("%s: %s + %d%% (+%s) = %s%s" % [Economy.display_name(id) if id != Economy.RAW else "Raw minerals",
			Economy.fmt(before), roundi((mult - 1.0) * 100.0), Economy.fmt(before * (mult - 1.0)),
			Economy.fmt(before * mult), unit])
	if lines.is_empty():
		return []
	return ["Supports +%d%%" % roundi(best * 100.0), HeroTag.Tone.GOOD,
		"City support applies to the combined output of its districts and buildings.\n\n" \
			+ "\n".join(lines) + "\n\nPlanet supports from the Orbit come on top of this result."]

func _build_city_panel(city: POIData, planet: PlanetData) -> void:
	_orbit_panel_open = false
	var keep_scroll := 0
	if _city_scroll != null and is_instance_valid(_city_scroll) and _city_scroll_label == city.label:
		keep_scroll = _city_scroll.scroll_vertical
	_active_district_poi = null
	_city_panel_poi = city
	_nav_visit(planet, {"city": city.label}, city.display_name)
	var panel_content := $SidePanel/Layout/PanelContent
	var old := panel_content.get_node_or_null("DistrictBuildPanel")
	if old:
		old.name = "__freeing_district__"
		old.queue_free()
		_bar_meta.clear()
	var pp := GameState.get_planet(planet.seed)
	var lv := Leveling.city_level(pp, city)
	var root := VBoxContainer.new()
	root.name = "DistrictBuildPanel"
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)

	if GameState.planet_view_unlocked and not ColonyTutorial.is_simulation():
		var back := LeftPanel.back_button(planet.planet_name.to_upper())
		back.pressed.connect(func() -> void:
			AudioManager.play("click")
			_city_panel_poi = null
			_frame_zoom(ZOOM_MIN)
			_build_planet_overview(planet))
		_mount_above_hero(back, root)

	# Hero: the City, its level and how far it is from the next one
	var count := Leveling.city_district_count(planet, city)
	var max_d := Leveling.city_max_districts(lv, planet)
	# no tags under the name (playtest 30.10): the same facts are rows below
	_set_hero(Narrative.ui("course.city_title", {"level": lv}), city.shown_name(), [])

	# Districts
	var body_scroll := ScrollContainer.new()
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_style_scroll(body_scroll)
	root.add_child(body_scroll)
	_city_scroll = body_scroll
	_city_scroll_label = city.label
	body_scroll.call_deferred("set", "scroll_vertical", keep_scroll)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.add_child(body)
	# the City's supports as a row (no "next level" line — playtest 31.10)
	var sup := _city_support_tag(planet, pp, city)
	if not sup.is_empty():
		body.add_child(_info_line("Supports", _city_support_summary(planet, pp, city), String(sup[2])))
	# DISTRICTS, the Capital first, set apart from the others by a rule
	body.add_child(SectionHeader.create("DISTRICTS", "%d/%d" % [count, max_d]))
	_poi_overview_cards.clear()
	body.add_child(_build_district_overview_card(city, planet, pp, panel_content, body, true))
	body.add_child(HSeparator.new())
	var add_card := _build_add_district_card(planet, count < max_d, false, city)
	if count >= max_d:
		# a hint, not a button: it must not look like ADD DISTRICT
		add_card.queue_free()
		add_card = VBoxContainer.new()
		var full := Label.new()
		full.text = Narrative.ui("course.city_full")
		full.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		full.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_apply_orbitron(full, 9)
		full.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
		add_card.add_child(full)
	for child: POIData in planet.custom_pois:
		if child.parent_city == city.label and not child.is_orbital():
			body.add_child(_build_district_overview_card(child, planet, pp, panel_content, body))
	body.add_child(add_card)
	if TutorialManager.get_action_step_type() == "district" and count < max_d and add_card.get_child_count() > 0:
		_tut_highlight_node = add_card.get_child(0) as Control
		_start_tut_node_pulse(_tut_highlight_node)

	# City level up
	root.add_child(HSeparator.new())
	root.add_child(_with_demolish(_build_city_level_row(city, planet, pp), city))
	panel_content.add_child(root)

## "CITY LEVEL UP" — needs enough district levels in the City; costs credits +
## population; each level lets the City hold more districts.
func _build_city_level_row(city: POIData, planet: PlanetData, pp: PlanetProgress) -> Button:
	var lv := Leveling.city_level(pp, city)
	var next := lv + 1
	var credits := Leveling.city_level_credits(next)
	var pop := Leveling.city_level_pop(next)
	var upgrading := pp.city_upgrading.has(city.label)
	var btn := IconButton.create(Narrative.ui("course.city_level_up", {"level": lv, "next": next}), "upgrade", IconButton.Variant.POSITIVE)
	if ColonyTutorial.is_simulation() and ColonyTutorial.permits_level(planet, city, true):
		_start_tut_node_pulse(btn)
	btn.counter_items = PackedStringArray(["credits:" + Economy.fmt(credits), "worker:" + Economy.fmt(pop)])
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if upgrading:
		btn.label_text = "LEVELLING UP…"
		btn.counter_items = PackedStringArray()
		btn.counter = "Lv %d → %d" % [lv, next]
		ProgressFill.attach(btn, _poi_bar_color(city),
			func() -> float: return float(pp.city_upgrading.get(city.label, 1.0)), true)
		btn.pressed.connect(func() -> void:
			_ask_cancel_upgrade("City level-up", func() -> String:
				return "%s credits" % Economy.fmt(Settlement.cancel_level(pp, city, true))))
		return btn
	_live_enable(btn, func() -> bool:
		return ColonyTutorial.permits_level(planet, city, true) \
			and Leveling.city_level_block(planet, pp, city) == "" and GameState.credits >= credits)
	var city_tip := func() -> void:   # re-read while it is up (credits, workers, levels change)
		var tip := "\n".join([_bb("Lv %d  →  [b]Lv %d[/b]" % [lv, next], "#e8ecf6"), "",
			_change_row("district", float(Leveling.city_max_districts(lv, planet)), float(Leveling.city_max_districts(next, planet))),
			_bb("Needs %d district levels in the City (has %d)." % [Leveling.city_level_req(next),
				Leveling.city_district_levels(planet, pp, city)], BB_DIM)])
		var block_now := Leveling.city_level_block(planet, pp, city)
		if block_now != "":
			tip += "\n\n" + _bb("➡ " + block_now, BB_BAD)
		TooltipManager.show_tip("City level up", tip)
		TooltipManager.set_footer("", _cost_bb(credits, pop, planet, pp), GameState.credits >= credits)
	btn.mouse_entered.connect(func() -> void: TooltipManager.live(city_tip))
	btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	btn.pressed.connect(func() -> void:
		TooltipManager.hide_tip()
		if _city_level_up(city, planet):
			_build_city_panel(city, planet))
	_notify_tutorial_city_level_btn(btn)
	return btn

## A City's level-up timer ran out.
func _on_city_leveled(planet_seed: int, _city_label: String, _level: int, unlocked_planet_view: bool) -> void:
	if current_data == null or current_data.seed != planet_seed:
		return
	# its sound: _on_upgrade_finished_sfx
	if unlocked_planet_view:
		_notify("planet_view_unlocked", {"world": current_data.planet_name})
	_refresh_active_panel()

func _notify_tutorial_city_level_btn(btn: Button) -> void:
	if TutorialManager.get_action_step_type() != "city_level_up":
		return
	_tut_highlight_node = btn
	_start_tut_node_pulse(btn)

## New minerals on this world: the details panel lists them (the news bar
## tells it: "Prospectors … report").
func _on_minerals_discovered(body_seed: int, _ids: Array) -> void:
	if current_data == null or current_data.seed != body_seed:
		return
	_build_details_panel(current_data)

## A notification for the news bar: refunds, moves, milestones. Clicking it
## brings the camera back to `poi` (or this world).
func _notify(event_id: String, tokens: Dictionary, poi: POIData = null) -> void:
	var loc := {}
	if current_data != null:
		loc = {"seed": current_data.seed}
		if poi != null:
			loc["label"] = poi.label
	NewsFeed.post_story(event_id, tokens, "", "", false, loc)

## A hint in the objectives card (what to do now, why something can't be
## done); the same title replaces its earlier one.
func _show_unlock_toast(title_txt: String, body_txt: String) -> void:
	NewsFeed.show_message("planet_toast:" + title_txt.to_lower(),
		current_data.planet_name if current_data != null else "Notice", title_txt.to_upper(), body_txt)

func _build_district_panel(poi: POIData, planet: PlanetData) -> void:
	_orbit_panel_open = false
	if poi.is_city() and planet != null and planet.seed == GameState.home_planet_seed:
		Guide.note_capital_opened()   # the tutorial's "Open the Capital District"
	# keep the body's scroll position when the same district is rebuilt in place
	var saved_scroll := 0
	if _district_body_scroll != null and is_instance_valid(_district_body_scroll) \
			and _district_scroll_label == poi.label:
		saved_scroll = _district_body_scroll.scroll_vertical
	_active_district_poi = poi   # remember for _on_building_constructed
	_city_panel_poi = null
	_nav_visit(planet, {"district": poi.label}, poi.display_name)
	var panel_content := $SidePanel/Layout/PanelContent
	var old := panel_content.get_node_or_null("DistrictBuildPanel")
	if old:
		# Save scroll position before destroying
		for child in old.get_children():
			if child is ScrollContainer and (child as ScrollContainer).visible:
				_panel_scroll_pos = (child as ScrollContainer).scroll_vertical
				break
		old.name = "__freeing_district__"   # free name slot before queue_free
		old.queue_free()
		_bar_meta.clear()
		if _active_slot_dropdown != null and is_instance_valid(_active_slot_dropdown):
			_active_slot_dropdown.queue_free()
		_active_slot_dropdown = null

	var pp   := GameState.get_planet(planet.seed)
	var root := VBoxContainer.new()
	root.name = "DistrictBuildPanel"
	root.set_meta("district", poi.label)   # lets a re-click toggle to the City
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)

	# Above the name: the way back up (districts and the Capital District live in
	# a City) and the rename button.
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 6)
	top_row.alignment = BoxContainer.ALIGNMENT_END
	var parent_city := _find_poi(planet, poi.parent_city) if not poi.is_city() else poi
	if poi.is_orbital():
		var oback := LeftPanel.back_button("ORBIT")
		oback.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		oback.pressed.connect(func() -> void:
			AudioManager.play("click")
			_frame_zoom(ZOOM_MIN)
			_build_orbit_panel(planet))
		top_row.add_child(oback)
	if parent_city != null and not ColonyTutorial.is_simulation():
		var back := LeftPanel.back_button(parent_city.shown_name().to_upper())
		back.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		back.mouse_exited.connect(func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		var cap_parent := parent_city
		back.pressed.connect(func() -> void:
			AudioManager.play("click")
			_select_district_on_planet(cap_parent.label)
			_frame_poi(cap_parent)
			_build_city_panel(cap_parent, planet))
		back.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top_row.add_child(back)

	# Hero: the district, its level and what its site offers (coast, energy potential)
	var dist_lv: int = pp.district_levels.get(poi.label, 1)
	var kind := "Capital District" if poi.is_city() else poi.type_label()
	# the features it stands on (x2) or near (x1.5); nothing for the rest
	var site_tags: Array = []
	for fid: String in FeatureMap.CATALOGUE:
		if poi.is_orbital():
			break   # the Orbit takes no geography bonus (Cities do, playtest 07.11)
		if not poi.site_features.has(fid) or FeatureMap.helped_families(fid) == "":
			continue
		var share := float(poi.site_features[fid])
		site_tags.append(["%s %s" % [FeatureMap.feature_label(fid), _feature_step_text(share)],
			HeroTag.Tone.GOOD if share >= 1.0 else HeroTag.Tone.PLAIN,
			"%s %s: %s %s here." % ["On" if share >= 1.0 else "Near", FeatureMap.feature_name(fid),
				FeatureMap.helped_families(fid), _feature_step_text(share)]])
	# geography lives in the District Income row's tooltip now, not as tags (playtest 30.10);
	# the ground it stands on is named in the caption, as on the placement card (playtest 07.11)
	var ground: Array[String] = []
	if not poi.is_orbital():
		for fid: String in FeatureMap.CATALOGUE:
			if float(poi.site_features.get(fid, 0.0)) >= 1.0:
				ground.append(FeatureMap.feature_name(fid))
	var cap_txt := "%s - Level %d" % [kind, dist_lv]
	if not poi.is_orbital():
		cap_txt += "  //  " + (" // ".join(ground) if not ground.is_empty() else "Open ground")
	_set_hero(cap_txt, poi.capital_shown_name() if poi.is_city() else poi.shown_name(), [])

	# Rename (opens a small popup)
	var cap_poi_rename  := poi
	var cap_planet_ren  := planet
	var rename_btn := IconButton.create("", "rename")
	rename_btn.mouse_entered.connect(func() -> void: TooltipManager.show_tip("Rename", "Give this district a new name."))
	rename_btn.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	rename_btn.pressed.connect(func() -> void:
		var capital := cap_poi_rename.is_city()   # renames the Capital, not its City
		var rp := ModalPopup.open(self, "Rename Capital" if capital else "Rename District", "rename")
		var edit := LineEdit.new()
		edit.text = cap_poi_rename.capital_shown_name() if capital else cap_poi_rename.shown_name()
		edit.max_length = 28
		rp.add_content(edit)
		var ok := rp.confirm_button()
		ok.label_text = "RENAME"
		ok.icon_name = "rename"
		var commit := func() -> void:
			var trimmed := edit.text.strip_edges()
			if not trimmed.is_empty() and capital:
				cap_poi_rename.capital_name = trimmed
			elif not trimmed.is_empty():
				cap_poi_rename.display_name = trimmed   # names may repeat; the id stays
			rp.close()
			GameState.planet_progress_changed.emit(cap_planet_ren.seed)
			_build_district_panel(cap_poi_rename, cap_planet_ren)
		ok.pressed.connect(commit)
		edit.text_submitted.connect(func(_t: String) -> void: commit.call())
		edit.grab_focus.call_deferred()
		edit.select_all.call_deferred())
	top_row.add_child(rename_btn)
	_mount_above_hero(top_row, root)

	var slots_used  := pp.slots_used_in_district(poi.label)
	var slots_total := pp.district_slots(poi)

	root.add_child(HSeparator.new())   # separate totals and bonuses from the header

	# Totals here, one row (playtest 31.10): the energy balance, the people at
	# work and the housing — district, buildings and (Capital) the City centre
	var used_here := Economy.district_pop_used(pp, poi) - _constructing_workers(pp, poi)
	var housed_here := Economy.district_housing(planet, pp, poi)
	var tot_row := HBoxContainer.new()
	var tk := _key_label("production", "Total",
		"Everything here together. The District and Buildings rows below split what is made per cycle.")
	tot_row.add_child(tk)
	var tot_chips := HBoxContainer.new()
	tot_chips.add_theme_constant_override("separation", 8)
	tot_chips.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# everything made here per cycle — the district and its buildings — so
	# nothing in the rows below is missing from the total (playtest 31.10)
	var all_inc := {}
	var tdef := ProductionManager.district_def(poi)
	if tdef != null and not poi.constructing:
		var dinc := ProductionManager.district_income_shown(pp, poi)
		for id: String in dinc:
			all_inc[id] = float(all_inc.get(id, 0.0)) + float(dinc[id])
	var tb := _district_buildings_sums(pp, poi)
	for id: String in tb:
		all_inc[id] = float(all_inc.get(id, 0.0)) + float(tb[id])
	for id: String in all_inc:
		# the real total: with the City / planet / companion supports the rows
		# below leave out (they show in Bonuses) — playtest 07.11
		var tv := float(all_inc[id]) * Economy.scope_bonus(pp, poi.label, id, planet)
		if id == Economy.ENERGY or id == Economy.POPULATION or tv < 0.001:
			continue
		var shown := shown_raw_id(id)
		var rcol := Color(0.85, 0.78, 0.70) if shown == Economy.RAW else Economy.color_of(shown)
		tot_chips.add_child(_mini_chip(shown,
			"+" + (Economy.fmt(tv) if tv >= 1000.0 else BuildingDef._num(snappedf(tv, 0.1))), rcol,
			_res_title(id), _res_chip_tip(id, tv, "the district and its buildings, with its supports")))
	# each chip explains itself (playtest 31.10: one tip per value)
	var e_chip := _mini_chip("energy", "", Economy.color_of(Economy.ENERGY),
		"Energy", "This district's energy balance: what it makes minus what its buildings use.")
	_active_district_energy_lbl = e_chip.get_child(1) as Label
	_refresh_district_energy_lbl()
	tot_chips.add_child(e_chip)
	tot_chips.add_child(_mini_chip("worker", Economy.fmt(used_here), Color(0.85, 0.88, 1.0),
		"Workers", "People working here: the district itself and its buildings."))
	tot_chips.add_child(_mini_chip("population", Economy.fmt(housed_here), Economy.color_of(Economy.POPULATION),
		"Housing", "Homes here: the district and its buildings%s." % (
			", and the City centre (%s)" % Economy.fmt(ColonyTutorial.city_housing(planet, poi, pp)) if poi.is_city() else "")))
	var tot_m := MarqueeLabel.wrap(tot_chips)   # glides when it runs long
	tot_m.align = 1.0
	tot_m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tot_row.add_child(tot_m)
	root.add_child(tot_row)

	var base_row := _build_district_base_row(poi, planet, pp)
	if base_row != null:
		root.add_child(base_row)
	var bonus_row := _build_district_bonus_row(poi, planet)
	if bonus_row != null:
		root.add_child(bonus_row)
	root.add_child(HSeparator.new())

	# Connect production updates to refresh bar fills live
	if not ProductionManager.building_progress_changed.is_connected(_on_production_update):
		ProductionManager.building_progress_changed.connect(_on_production_update)
	if not ProductionManager.building_constructed.is_connected(_on_building_constructed):
		ProductionManager.building_constructed.connect(_on_building_constructed)
	if not ProductionManager.building_toggled.is_connected(_on_building_toggled):
		ProductionManager.building_toggled.connect(_on_building_toggled)
	if not ProductionManager.building_ticked.is_connected(_on_building_ticked_night):
		ProductionManager.building_ticked.connect(_on_building_ticked_night)

	# ── Scrollable body: buildings, empty slots and (for a City) its districts ─
	# Wrapped in a plain container so the panel-switch code (which looks for a
	# direct ScrollContainer child) doesn't mix this scroll with the overview's.
	var body_wrap := MarginContainer.new()
	body_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body_wrap)
	var body_scroll := ScrollContainer.new()
	body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_style_scroll(body_scroll)
	body_wrap.add_child(body_scroll)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_scroll.add_child(body)
	_district_body_scroll = body_scroll
	_district_scroll_label = poi.label
	body_scroll.call_deferred("set", "scroll_vertical", saved_scroll)

	# ── Installed buildings as ListItem cards ─────────────────────────────────
	# One card per building entry; amount field drives ×N display and output scaling
	var bhead := HBoxContainer.new()
	var bsec := SectionHeader.create("BUILDINGS", "%d/%d" % [slots_used, slots_total])
	bsec.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bhead.add_child(bsec)
	body.add_child(bhead)
	# buildings always stack: one card per type (×N) with [−] [+] (playtest 30.10)
	var stacked := true
	var installed := pp.buildings_in_district(poi.label)
	installed.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:   # same order as the build list
		var dx := BuildingDef.find(x.get("building_id", ""))
		var dy := BuildingDef.find(y.get("building_id", ""))
		return dx != null and dy != null and dx.list_order() < dy.list_order())
	for entry: Dictionary in installed:
		var bid: String = entry.get("building_id", "")
		var def := BuildingDef.find(bid)
		if def == null:
			continue
		var pm_key: String = "%d:%s:%s" % [planet.seed, poi.label, entry.get("uid", "-1")]
		var amount: int    = entry.get("amount", 1)
		if entry.get("constructing", false):
			body.add_child(_build_construction_bar(def, pm_key, entry))
		elif stacked or amount <= 1 or def.building_id == "spaceport":
			body.add_child(_build_production_bar(def, pm_key, planet.seed, amount, poi, planet, pp, entry))
		else:
			for _k in amount:   # one card each; their [−] demolishes one of the stack
				body.add_child(_build_production_bar(def, pm_key, planet.seed, 1, poi, planet, pp, entry, true))

	# ── Empty slot "+" cards ──────────────────────────────────────────────────
	var total_slots := pp.district_slots(poi)
	var used_slots  := pp.slots_used_in_district(poi.label)
	var free_slots := total_slots - used_slots
	for si in free_slots:
		body.add_child(_build_slot_card(poi, planet, pp, body, si))

	# ── Level info (bottom, below the scrolling body) ────────────────────────

	root.add_child(HSeparator.new())

	# Level up: costs population, raises the district's building slots.
	var lv_btn := _build_district_level_row(poi, planet, pp, dist_lv) as Button
	# the Capital's Demolish lives on the City panel
	root.add_child(_with_demolish(lv_btn, poi) if not poi.is_city() and not poi.is_orbital() else lv_btn)
	if not lv_btn.disabled:
		_notify_tutorial_district_upgrade_btn(lv_btn)

	panel_content.add_child(root)
	_notify_tutorial_district_opened(poi, root)

## Opens a district-style build panel for an orbiting station.
func _open_station_district(ship: ShipData, _planet_cont: Control) -> void:
	if current_data == null: return
	# Build a synthetic POI that represents the station
	var poi := POIData.new()
	poi.label    = ship.ship_name
	poi.poi_type = POIData.POIType.STATION
	poi.level    = 1

	# Ensure ship buildings are mirrored into pp.buildings under this district id
	var pp := GameState.get_planet(ship.orbit_seed)
	if pp == null: return

	# Remove any stale entries for this station district, then re-add from ship.buildings
	var kept: Array[Dictionary] = []
	for b2: Dictionary in pp.buildings:
		if b2.get("district_id", "") != ship.ship_name:
			kept.append(b2)
	pp.buildings = kept
	for b in ship.buildings:
		if b is Dictionary:
			var entry: Dictionary = (b as Dictionary).duplicate()
			entry["district_id"] = ship.ship_name
			pp.buildings.append(entry)

	# Hook: keep ship.buildings in sync when the district panel modifies pp.buildings
	# (handled by storing ship ref in _active_station_ship and syncing in _on_building_constructed)
	_active_station_ship = ship

	_build_district_panel(poi, current_data)

var _active_station_ship: ShipData = null

## Rendezvous picker — full-screen overlay listing other ships in orbit.
func _show_rendezvous_picker(ship: ShipData, layer: OrbitalLayer) -> void:
	if current_data == null:
		return
	var others: Array[ShipData] = []
	for s: ShipData in ShipManager.ships_for(current_data.seed):
		if s.ship_id != ship.ship_id and s.rendezvous_target_id == "":
			others.append(s)
	if others.is_empty():
		return

	var overlay := ColorRect.new()
	overlay.color = Color(0, 0, 0, 0.55)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	planet_renderer.get_parent().add_child(overlay)

	var panel := PanelContainer.new()
	panel.theme_type_variation = &"PopupCard"
	panel.set_anchors_preset(Control.PRESET_CENTER)
	overlay.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	vbox.custom_minimum_size = Vector2(220, 0)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "Select Rendezvous Target"
	_apply_orbitron(title, 8)
	title.add_theme_color_override("font_color", UIStyle.color(&"text"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	for tgt: ShipData in others:
		var btn := IconButton.create(tgt.ship_name.to_upper(), "defense" if tgt.ship_type == "station" else "rocket")
		btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
		btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
		var cap_tgt := tgt
		btn.pressed.connect(func() -> void:
			overlay.queue_free()
			ship.rendezvous_base_speed = ship.orbit_speed
			ship.rendezvous_target_id  = cap_tgt.ship_id
			layer.deselect())
		vbox.add_child(btn)

	var cancel_btn := IconButton.create_text("CANCEL")
	cancel_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	cancel_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	cancel_btn.pressed.connect(func() -> void: overlay.queue_free())
	vbox.add_child(cancel_btn)
	RowReveal.play(vbox, 1.0, true)   # the targets come in one by one

## Transfer panel — shown when rendezvous is complete. Floating panel next to the ships.
func _show_transfer_panel(ship: ShipData, target: ShipData, layer: OrbitalLayer) -> void:
	# Re-select the shuttle so the user can see the panel
	layer.select_ship(ship)

	var cont: Control = planet_renderer.get_parent()

	var panel := PanelContainer.new()
	panel.theme_type_variation = &"PopupCard"
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	cont.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.custom_minimum_size = Vector2(280, 0)
	panel.add_child(vbox)

	# Header
	var hdr := Label.new()
	hdr.text = "⟐  %s  ↔  %s" % [ship.ship_name, target.ship_name]
	_apply_orbitron(hdr, 7)
	hdr.add_theme_color_override("font_color", UIStyle.color(&"text"))
	hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(hdr)

	var sep := HSeparator.new()
	vbox.add_child(sep)

	# Two-column layout: shuttle | station
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 12)
	vbox.add_child(cols)

	# Array wrapper so the lambda can reference itself after assignment
	var rebuild_ref: Array[Callable] = []

	var _build_transfer_cols := func() -> void:
		for c: Node in cols.get_children():
			c.queue_free()
		await get_tree().process_frame

		for side: int in 2:
			var src: ShipData = ship if side == 0 else target
			var dst: ShipData = target if side == 0 else ship
			var col := VBoxContainer.new()
			col.add_theme_constant_override("separation", 4)
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cols.add_child(col)

			var col_lbl := Label.new()
			col_lbl.text = src.ship_name
			_apply_orbitron(col_lbl, 7)
			col_lbl.add_theme_color_override("font_color", UIStyle.color(&"text"))
			col_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			col_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			col.add_child(col_lbl)

			if src.cargo.is_empty():
				var empty_lbl := Label.new()
				empty_lbl.text = "(empty)"
				_apply_orbitron(empty_lbl, 6)
				empty_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_muted"), 0.60))
				empty_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
				empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				col.add_child(empty_lbl)
			else:
				for res_id: String in src.cargo.keys():
					var rd: ResourceData = GameState.known_resources.get(res_id, null)
					if rd == null: continue
					var amt: int = int(src.cargo[res_id])

					var row := HBoxContainer.new()
					row.add_theme_constant_override("separation", 6)
					col.add_child(row)

					var sq := _mineral_grid_card(rd, float(amt), false)
					sq.custom_minimum_size = Vector2(36, 36)
					row.add_child(sq)

					var info := VBoxContainer.new()
					info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					info.mouse_filter = Control.MOUSE_FILTER_IGNORE
					row.add_child(info)

					var res_lbl := Label.new()
					res_lbl.text = rd.unique_name
					_apply_orbitron(res_lbl, 6)
					res_lbl.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
					res_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
					info.add_child(res_lbl)

					var amt_lbl := Label.new()
					amt_lbl.text = "x%d" % amt
					_apply_orbitron(amt_lbl, 6)
					amt_lbl.add_theme_color_override("font_color", Color(UIStyle.color(&"text_subtle"), 0.70))
					amt_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
					info.add_child(amt_lbl)

					var arrow: String = "→" if side == 0 else "←"
					var xfer_btn := IconButton.create("TRANSFER " + arrow, "move", IconButton.Variant.NEUTRAL)
					xfer_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
					xfer_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
					var cap_rid := res_id; var cap_src := src; var cap_dst := dst
					xfer_btn.pressed.connect(func() -> void:
						var move_amt: int = int(cap_src.cargo.get(cap_rid, 0))
						if move_amt <= 0: return
						cap_src.cargo.erase(cap_rid)
						cap_dst.cargo[cap_rid] = cap_dst.cargo.get(cap_rid, 0) + move_amt
						if not rebuild_ref.is_empty(): rebuild_ref[0].call())
					col.add_child(xfer_btn)

	rebuild_ref.append(_build_transfer_cols)
	_build_transfer_cols.call()

	var close_row := HBoxContainer.new()
	vbox.add_child(close_row)
	var close_sp := Control.new()
	close_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	close_row.add_child(close_sp)
	var close_btn := IconButton.create_text("DONE")
	close_btn.mouse_entered.connect(func() -> void: CursorManager.set_state(CursorManager.State.POINTER))
	close_btn.mouse_exited.connect( func() -> void: CursorManager.set_state(CursorManager.State.NORMAL))
	close_btn.pressed.connect(func() -> void: panel.queue_free())
	close_row.add_child(close_btn)

func _sync_station_buildings() -> void:
	if _active_station_ship == null or not is_instance_valid(_active_station_ship):
		return
	var pp := GameState.get_planet(_active_station_ship.orbit_seed)
	if pp == null: return
	var dist_id: String = _active_station_ship.ship_name
	_active_station_ship.buildings.clear()
	for b: Dictionary in pp.buildings:
		if b.get("district_id", "") == dist_id:
			_active_station_ship.buildings.append(b)

func _spawn_terrain_hit(screen_pos: Vector2, ptype: int) -> void:
	# Map planet type → sound key and particle color
	var sound_key: String
	var particle_color: Color
	match ptype:
		PlanetData.Type.TERRAN:
			sound_key      = "terrain_earth"
			particle_color = Color(0.18, 0.40, 0.15)   # grass green
		PlanetData.Type.ARID:
			sound_key      = "terrain_sand"
			particle_color = Color(0.68, 0.52, 0.22)   # sand ochre
		PlanetData.Type.ICE:
			sound_key      = "terrain_ice"
			particle_color = Color(0.82, 0.92, 1.00)   # ice blue-white
		PlanetData.Type.VOLCANIC:
			sound_key      = "terrain_fire"
			particle_color = Color(1.00, 0.32, 0.05)   # lava orange
		PlanetData.Type.GAS_GIANT:
			sound_key      = "terrain_gas"
			particle_color = Color(0.72, 0.58, 0.38)   # gas amber
		PlanetData.Type.MOON, PlanetData.Type.ASTEROID:
			sound_key      = "terrain_dust"
			particle_color = Color(0.55, 0.53, 0.49)   # grey dust
		_:
			sound_key      = "terrain_earth"
			particle_color = Color(0.40, 0.36, 0.28)

	# TERRAN: deeper inside the circle, bias toward water vs land by longitude (simple heuristic)
	if ptype == PlanetData.Type.TERRAN:
		var local_pos := screen_pos - planet_renderer.global_position - planet_renderer.size * 0.5
		if local_pos.x < 0:
			sound_key      = "terrain_water"
			particle_color = Color(0.08, 0.42, 0.72)

	AudioManager.play(sound_key, -3.0)
	_burst_particles(screen_pos, particle_color)

func _burst_particles(pos: Vector2, col: Color) -> void:
	var particles := CPUParticles2D.new()
	particles.position = pos
	particles.emitting = false
	particles.one_shot = true
	particles.explosiveness = 1.0
	particles.amount = 3
	particles.lifetime = 0.55
	particles.speed_scale = 1.0

	particles.direction = Vector2(0, -1)
	particles.spread = 180.0
	particles.gravity = Vector2(0, 280)
	particles.initial_velocity_min = 60.0
	particles.initial_velocity_max = 140.0
	particles.scale_amount_min = 2.5
	particles.scale_amount_max = 5.0
	particles.color = col

	# Slight color variation
	var gradient := Gradient.new()
	gradient.set_color(0, col)
	gradient.set_color(1, Color(col.r, col.g, col.b, 0.0))
	particles.color_ramp = gradient

	add_child(particles)
	particles.emitting = true
	# Auto-free after particles finish
	get_tree().create_timer(1.2).timeout.connect(func() -> void:
		if is_instance_valid(particles):
			particles.queue_free())

func _on_seed_clicked(event: InputEvent, s: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		DisplayServer.clipboard_set(ColonyTutorial.seed_label(s))

func _build_rings(data: PlanetData) -> void:
	if _ring_back  and is_instance_valid(_ring_back):  _ring_back.queue_free()
	if _ring_front and is_instance_valid(_ring_front): _ring_front.queue_free()
	_ring_back  = null
	_ring_front = null
	_ring_particles.clear()
	_ring_angle = 0.0
	if not data.has_rings:
		return

	# generate a few particles with seed-based positions
	var rng := RandomNumberGenerator.new()
	rng.seed = data.seed ^ 0x52494E47
	var ptc_count: int = rng.randi_range(2, 4)
	for _p in ptc_count:
		_ring_particles.append({
			"angle":  rng.randf_range(0.0, TAU),
			"dist_t": rng.randf_range(0.15, 0.85),   # lerp between inner/outer
			"size":   rng.randf_range(3.0, 6.0),
			"speed":  rng.randf_range(0.04, 0.10),
		})

	# both ring nodes live inside PlanetContainer so z_index is comparable to planet_renderer
	var container: Control = planet_renderer.get_parent()
	planet_renderer.z_index = 5   # explicit so ring nodes can go above/below

	_ring_back = Node2D.new()
	_ring_back.z_as_relative = false
	_ring_back.z_index = 4
	container.add_child(_ring_back)
	_ring_back.draw.connect(func() -> void: _draw_planet_rings(_ring_back, PI, TAU, true))

	_ring_front = Node2D.new()
	_ring_front.z_as_relative = false
	_ring_front.z_index = 6
	container.add_child(_ring_front)
	_ring_front.draw.connect(func() -> void: _draw_planet_rings(_ring_front, 0.0, PI, false))

	# POILayer must stay above ring_front so labels are never covered
	poi_layer.z_as_relative = false
	poi_layer.z_index = 10

func _draw_planet_rings(target: Node2D, from_a: float, to_a: float, is_back: bool) -> void:
	if current_data == null or not current_data.has_rings:
		return
	var r:    Rect2 = planet_renderer.get_rect()
	var cx:   float = r.position.x + r.size.x * 0.5
	var cy:   float = r.position.y + r.size.y * 0.5
	var half: float = _planet_r_px() * RING_SCALE
	# Rings sit ~15° off edge-on; camera tilt opens/closes them. Negative = seen
	# from below, which flips which half is in front — the same draw split still holds.
	var yr:   float = sin(RING_VIEW_ANGLE + planet_renderer.tilt)
	var ir:   float = half * current_data.ring_inner
	var or_:  float = half * current_data.ring_outer
	var col:  Color = current_data.ring_color
	var bands: int  = 11
	for k in bands:
		var t:   float = float(k) / float(bands - 1)
		# Cassini-like gap near the middle
		var gap_alpha: float = 1.0 - smoothstep(0.0, 1.0, 1.0 - abs(t - 0.52) * 6.0)
		var rx:  float = lerp(ir, or_, t)
		var base_alp: float = 0.72 if is_back else 0.85
		var alp: float = col.a * lerp(base_alp * 0.55, base_alp, 1.0 - abs(t - 0.5) * 2.0) * gap_alpha
		var pts := PackedVector2Array()
		var steps := 80
		for s in steps + 1:
			var a := from_a + (to_a - from_a) * float(s) / float(steps)
			pts.append(Vector2(cx + cos(a) * rx, cy + sin(a) * rx * yr))
		target.draw_polyline(pts, Color(col.r, col.g, col.b, alp), 2.0, true)

	# ring POIs — same depth-faking trick as particles, only in front node
	if not is_back and current_data != null:
		for pd: POIData in current_data.custom_pois:
			if pd.type_tag != "ring":
				continue
			var pa: float  = fposmod(deg_to_rad(pd.lon_deg) + _ring_angle, TAU)
			var dt: float  = pd.lat_deg   # dist_t stored in lat_deg
			var rx: float  = lerp(ir, or_, dt)
			var px: float  = cx + cos(pa) * rx
			var py: float  = cy + sin(pa) * rx * yr
			var depth: float = (sin(pa) + 1.0) * 0.5
			var a: float   = lerp(0.20, 1.0, depth)
			var fc: Color  = Color(1.0, 0.92, 0.55, a)
			target.draw_circle(Vector2(px, py), 5.0, Color(0.0, 0.0, 0.0, a * 0.6))
			target.draw_circle(Vector2(px, py), 3.5, fc)
			if depth > 0.35:   # only show label when near front
				if _orbitron:
					target.draw_string(_orbitron, Vector2(px + 7, py + 4),
						pd.label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9,
						Color(1.0, 0.92, 0.55, a * 0.9))

	# particles: only draw in _ring_front (is_back=false) to avoid node-switch jump.
	if is_back:
		return
	for ptc: Dictionary in _ring_particles:
		var pa:    float = fposmod(ptc["angle"] + _ring_angle, TAU)
		var rx:    float = lerp(ir, or_, float(ptc["dist_t"]))
		var px:    float = cx + cos(pa) * rx
		var py:    float = cy + sin(pa) * rx * yr
		var ps:    float = float(ptc["size"])
		# depth: sin(pa) ranges -1 (top/back) to +1 (bottom/front)
		var depth: float = (sin(pa) + 1.0) * 0.5
		var palp:  float = col.a * lerp(0.22, 0.95, depth)   # dim when behind
		var psize: float = ps * lerp(0.5, 1.0, depth)         # smaller when behind
		target.draw_circle(Vector2(px, py), psize,
			Color(col.r * 1.1, col.g * 1.05, col.b, palp))
		target.draw_circle(Vector2(px, py), psize * 0.45,
			Color(1.0, 0.96, 0.88, palp * 0.9))
