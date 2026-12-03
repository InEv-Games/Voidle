## Inbox — autoload. The notifications panel (10.11): only what the player can
## act on now, not what already happened (that is the news bar's):
##   EXCAVATIONS  a dig that can start, or whose crews are waiting
##   EXPEDITIONS  the lunar lander to prepare, the Moon to scan / land on, the
##                rocket to launch or aim
##   TASKS        the objective in progress (after the tutorial)
##   STORY        side stories and scenes waiting (posted: the Guide, Bolo)
##   WARNINGS     energy short, housing full, storage full
## Most rows are worked out from the game as it is (every second) and go once
## done; story rows are posted and saved. A row's ✕ (X / LB) dismisses it until
## it changes. The news bar's flag button shows how many are new; O (or the
## flag, or the pad's shortcuts menu) opens it at the bottom right, the keys on
## its first row, and Esc / O / B closes it back to where they were.
## Saved in the game: GameState "inbox" (story rows); dismissed / seen ids in
## GameState.story_flags ("inbox_x:<id>", "inbox_seen:<id>").
extends Node

signal changed

const MAX := 30
const LAYER := 236
const W := 400.0
const MAX_H := 440.0
const POLL_SEC := 1.0
const MARGIN := 12.0

## Posted rows: { id, kind, icon, title, text, act: {...}, at: float }
var entries: Array = []
var _live: Array = []   # worked out each second
var _sig := ""
var _serial := 0
var _layer: CanvasLayer = null
var _poll := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	entries = GameState.inbox_data.duplicate(true)   # the save was read before this autoload
	GameState.save_deleted.connect(func() -> void:
		entries.clear()
		_live.clear()
		close()
		changed.emit())

# ── Rows ─────────────────────────────────────────────────────────────────────
## Posts (or refreshes) a row. `act`: {"loc": {…}} the camera there; {"story":
## "record" | "ruin"}; {"site": id}; {"companions": true}; {"tree": true};
## {"rocket": true} (start it); {} only to read.
func post(id: String, kind: String, icon: String, title: String, text := "", act := {},
		event_id := "", tokens: Dictionary = {}) -> void:
	if title == "":
		return
	if id == "":
		_serial += 1
		id = "e%d_%d" % [int(GameState.play_seconds), _serial]
	remove(id, false)
	entries.push_front({"id": id, "kind": kind, "icon": icon, "title": title, "text": text, "act": act,
		"at": GameState.play_seconds, "event_id": event_id, "tokens": tokens})
	GameState.story_flags.erase("inbox_x:" + id)
	GameState.story_flags.erase("inbox_seen:" + id)
	while entries.size() > MAX:
		entries.pop_back()
	_changed()

func post_story(id: String, event_id: String, icon: String, act: Dictionary, tokens: Dictionary = {}) -> void:
	post(id, "story", icon, _notice(event_id, "title", tokens), _notice(event_id, "body", tokens), act, event_id, tokens)

func _localized_row(row: Dictionary) -> Dictionary:
	var event_id := String(row.get("event_id", ""))
	var tokens: Dictionary = row.get("tokens", {})
	if event_id.is_empty():
		var id := String(row["id"])
		match id:
			"story:record": event_id = "ship_record"
			"story:ruin": event_id = "first_ruin"
			"story:bolo": event_id = "bolo_surface_invitation"
		if id.begins_with("story:agent:"):
			var agent := CompanionDef.find(id.trim_prefix("story:agent:"))
			if agent != null:
				event_id = "agent_joins"
				tokens = {"agent": agent.display_name}
	if event_id.is_empty():
		return row
	var copy := row.duplicate()
	copy["title"] = _notice(event_id, "title", tokens)
	copy["text"] = _notice(event_id, "body", tokens)
	return copy

func remove(id: String, emit := true) -> void:
	for i in range(entries.size() - 1, -1, -1):
		if String(entries[i]["id"]) == id:
			entries.remove_at(i)
	if emit:
		_changed()

func has(id: String) -> bool:
	for e: Dictionary in entries:
		if String(e["id"]) == id:
			return true
	return false

## Everything to show now, in its sections' order, dismissed ones left out.
func items() -> Array:
	if ColonyTutorial.active():
		var tutorial_items := ColonyTutorial.notifications()
		if ColonyTutorial.reached("dig"):
			var site := Excavations.find_site(ColonyTutorial.FIRST_DIG)
			if site != null:
				match Excavations.stage(site):
					Excavations.Stage.IDLE:
						tutorial_items.append(_course_dig_row("course:dig", "start", site.site_id))
					Excavations.Stage.READY:
						tutorial_items.append(_course_dig_row("course:dig_ready", "ready", site.site_id))
		return tutorial_items
	var out: Array = []
	for e: Dictionary in _live + entries:
		if not GameState.story_flags.has("inbox_x:" + String(e["id"])):
			out.append(_localized_row(e))
	var order := ["dig", "expedition", "task", "story", "warn"]
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return order.find(a["kind"]) < order.find(b["kind"]))
	return out

static func _course_dig_row(id: String, phase: String, site_id: String) -> Dictionary:
	var key := "notice.toppled_stones." + phase
	return _row(id, "dig", "explore",
		Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".title", {}, "The Toppled Stones"),
		Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".body"), {"site": site_id})

func unread() -> int:
	var n := 0
	for e: Dictionary in items():
		if not GameState.story_flags.has("inbox_seen:" + String(e["id"])):
			n += 1
	return n

## ✕ / X: gone until it changes (a live row comes back under a new id).
func dismiss(id: String) -> void:
	GameState.story_flags["inbox_x:" + id] = true
	_changed()

func _mark_seen() -> void:
	for e: Dictionary in items():
		GameState.story_flags["inbox_seen:" + String(e["id"])] = true
	changed.emit()

## What a row does when pressed.
func activate(e: Dictionary) -> void:
	if e.get("act", {}).has("course"):
		var target: Dictionary = e["act"]
		if not ColonyTutorial.allows_notification(target["course"]):
			return
		var view := get_tree().current_scene
		if view != null and view.has_method("_open_tutorial_district"):
			GameState.story_flags["inbox_seen:" + String(e["id"])] = true
			ColonyTutorial.note(ColonyTutorial.step())
			close()
			view.call("_open_tutorial_district", target["district"])
		return
	GameState.story_flags["inbox_seen:" + String(e["id"])] = true
	var act: Dictionary = e.get("act", {})
	var host := get_tree().current_scene
	close()
	if act.has("loc"):
		NewsFeed.go_to(act["loc"])
	elif act.has("site"):
		if host != null:
			StoryDialog.open(host, String(act["site"]))
	elif act.has("story"):
		Guide.play_side_story(String(act["story"]))
	elif act.has("companions"):
		if String(e["kind"]) == "story":
			remove(String(e["id"]), false)   # read: Bolo's news, a new Agent
		if host != null:
			CompanionGallery.open(host)
	elif act.has("tree"):
		HUDManager.press_shortcut("tree")
	elif act.has("rocket"):
		if host != null:
			ConfirmPanel.ask(host, Narrative.ui("inbox.launch_title"),
				Narrative.ui("inbox.launch_body", {"cost": Economy.cost_text(GameState.ROCKET_COST)}),
				Narrative.ui("button.launch"), func() -> void:
					if not GameState.start_rocket():
						AudioManager.play("error"))
	changed.emit()

func save_data() -> Array:
	return entries.duplicate(true)

func load_data(a: Array) -> void:
	entries = a.duplicate(true)
	_changed()

func _changed() -> void:
	_ping_if_new()
	changed.emit()
	_refresh_panel()

## A new unread row plays the notification sound (revision 12.11: they went
## unnoticed). The rows a game loads with don't: the first look only notes them.
const PING_EVENT := "ui/notification"
const WARNING_IDS := ["warn:energy", "warn:housing", "warn:storage", "warn:over_capacity"]
var _pinged := {}   # ids already heard (or there at load)
var _primed := false
func _ping_if_new() -> void:
	if NewsFeed.on_main_menu() or GameState.home_planet_seed < 0:
		_primed = false
		_pinged.clear()
		return
	var fresh := false
	for e: Dictionary in items():
		var id := String(e["id"])
		if _pinged.has(id) or GameState.story_flags.has("inbox_seen:" + id):
			continue
		_pinged[id] = true
		fresh = true
	if fresh and _primed:
		AudioManager.play(PING_EVENT)
	_primed = true

# ── What can be done now (worked out each second) ────────────────────────────
func _process(delta: float) -> void:
	_poll += delta
	if _poll < POLL_SEC:
		return
	_poll = 0.0
	if NewsFeed.on_main_menu() or GameState.home_planet_seed < 0 or not GameState.has_founded_city():
		if not _live.is_empty():
			_live.clear()
			_changed()
		return
	Guide._refresh_extras()   # the side stories, once they are open to the player
	if ColonyTutorial.active():
		var ids: PackedStringArray = []
		for e: Dictionary in items():
			ids.append(String(e["id"]))
		var course_sig := "|".join(ids)
		if course_sig != _sig:
			_sig = course_sig
			_changed()
		return
	var live: Array = []
	_add_digs(live)
	_add_expeditions(live)
	_add_task(live)
	_add_story(live)
	_add_warnings(live)
	for warning_id: String in WARNING_IDS:
		if not live.any(func(row: Dictionary) -> bool: return row["id"] == warning_id):
			GameState.story_flags.erase("inbox_x:" + warning_id)
			GameState.story_flags.erase("inbox_seen:" + warning_id)
			_pinged.erase(warning_id)
	var sig := ""
	for e: Dictionary in live:
		sig += String(e["id"]) + "|" + String(e["title"]) + "|" + String(e["text"]) + ";"
	_live = live
	if sig != _sig:
		_sig = sig
		_changed()

## The card as tall as its rows (up to MAX_H, then it scrolls), its
## bottom-right corner just above the news bar. Placed by position, not by
## anchors: reset_size() on a bottom-anchored card moved its bottom edge, and
## the card slid off the screen (revision 12.11).
func _fit_card(card: PanelContainer, scroll: ScrollContainer, list: VBoxContainer) -> void:
	if not is_instance_valid(card) or not is_instance_valid(list) or not card.is_inside_tree():
		return
	scroll.custom_minimum_size.y = minf(list.get_combined_minimum_size().y, MAX_H)
	card.size = Vector2.ZERO   # shrinks to its minimum
	var sz := card.get_combined_minimum_size()
	card.size = sz
	var vp := card.get_viewport_rect().size
	var bottom := vp.y - 30.0
	var bar = NewsFeed.get("_bar")
	if bar != null and is_instance_valid(bar) and (bar as Control).is_visible_in_tree():
		bottom = (bar as Control).get_global_rect().position.y - 6.0
	card.position = Vector2(vp.x - MARGIN - sz.x, maxf(MARGIN, bottom - sz.y))

static func _row(id: String, kind: String, icon: String, title: String, text: String, act := {}) -> Dictionary:
	return {"id": id, "kind": kind, "icon": icon, "title": title, "text": text, "act": act}

func _add_digs(out: Array) -> void:
	if not Guide.side_open():
		return   # after the tutorial (playtest 12.11)
	for w: ExcavationWorldDef in ExcavationWorldDef.all():
		var pd := w.planet()
		if pd == null or not GameState.is_scanned(pd.seed):
			continue
		var s := Excavations.next_site(w)
		if s == null:
			continue
		match Excavations.stage(s):
			Excavations.Stage.IDLE:
				# the first ruin is offered once, by its story row (12.11: both showed)
				if s.site_id == Guide.FIRST_RUIN and not Narrative.has_played("first_ruin_signal"):
					continue
				out.append(_row("dig:%s:idle" % s.site_id, "dig", "explore", _notice("dig_available", "title", {"site": s.display_name}),
					_notice("dig_available", "body", {"world": pd.planet_name}), {"site": s.site_id}))
			Excavations.Stage.READY:
				out.append(_row("dig:%s:ready" % s.site_id, "dig", "explore", _notice("dig_ready", "title", {"site": s.display_name}),
					_notice("dig_ready", "body"), {"site": s.site_id}))

func _add_expeditions(out: Array) -> void:
	var moon := GameState.home_moon()
	if moon != null:
		var mp := GameState.get_planet(moon.seed)
		var no_city := true
		for p: POIData in moon.custom_pois:
			if p.is_city() and not p.is_orbital():
				no_city = false
		# the lander's Central Orbit makes the Moon "colonized"; it still waits
		# for its first City (10.11: the scan row never came)
		if mp != null and no_city:
			if mp.lander_state == 1:
				if not GameState.is_scanned(moon.seed):
					out.append(_row("exp:moon_scan", "expedition", "rocket", _notice("moon_scan", "title"),
						_notice("moon_scan", "body"),
						{"loc": {"seed": moon.seed, "lander": true}}))
				else:
					out.append(_row("exp:moon_land", "expedition", "rocket", _notice("moon_land", "title"),
						_notice("moon_land", "body"), {"loc": {"seed": moon.seed, "lander": true}}))
			elif not mp.is_colonized and GameState.moon_colonize_block(moon.seed) == "":
				out.append(_row("exp:lander", "expedition", "rocket", _notice("lunar_lander", "title"),
					_notice("lunar_lander", "body"), {"loc": {"seed": moon.seed}}))
	var rst := GameState.expedition_state("rocket")
	if rst == "" and GameState.rocket_block() == "":
		out.append(_row("exp:rocket", "expedition", "rocket", _notice("rocket_launch", "title"),
			_notice("rocket_launch", "body"), {"rocket": true}))
	elif (rst == "preparing" or rst == "ready") \
			and GameState.rocket_target_block(int(GameState.expedition("rocket").get("target_seed", -1))) != "":
		out.append(_row("exp:rocket_target", "expedition", "rocket", _notice("rocket_target", "title"),
			_notice("rocket_target", "body"), {"loc": {"solar": true}}))

## The final rocket's current prerequisite, when it still needs one.
func _add_task(out: Array) -> void:
	if not GameState.showcase_mode and SkillTree.is_unlocked("lunar_program") and GameState.expedition_state("rocket") == "" \
			and not GameState.demo_completed:
		var block := GameState.rocket_block()
		if block != "":   # once it can start, EXPEDITIONS has "Launch the rocket"
			var act := {}
			if block.begins_with("Research"):
				act = {"tree": true}
			elif GameState.home_moon() != null and block.find("Moon") >= 0:
				act = {"loc": {"seed": GameState.home_moon().seed}}
			out.append(_row("task:final_rocket", "task", "rocket", _notice("final_rocket", "title"),
				_notice("final_rocket", "body", {"mined": Economy.fmt(minf(GameState.moon_local_moonstone, 100.0)), "next": block}), act))

## The written scenes the player opens when they like (B13): Bolo's talk
## about the Moon's signal, the expedition briefing.
func _add_story(out: Array) -> void:
	if GameState.showcase_mode:
		return
	if Excavations.lunar_signal_open():
		out.append(_row("story:lunar_signal", "story", "explore",
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.bolo_lunar_signal.title"),
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.bolo_lunar_signal.body"), {"story": "lunar_signal"}))
	# the Rim Echo done in an older save, or its scene left half-way
	if Excavations.is_done(Excavations.RIM_ECHO) and not Narrative.has_played("meet_burkai") and not Narrative.is_busy():
		out.append(_row("story:burkai", "story", "explore",
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.meet_burkai.title"),
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.meet_burkai.body"), {"story": "burkai"}))
	if GameState.story_flags.has("immortality_revealed") and not Narrative.has_played("mission_after_reveal") \
			and not Narrative.is_pending("mission_after_reveal"):
		out.append(_row("story:mission_after_reveal", "story", "rocket",
			Narrative.ui("story.mission_after_reveal.title"), Narrative.ui("story.mission_after_reveal.body"),
			{"story": "mission_after_reveal"}))
	if Excavations.briefing_open():
		out.append(_row("story:briefing", "story", "rocket",
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.expedition_briefing.title"),
			Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.expedition_briefing.body"), {"story": "briefing"}))

func _add_warnings(out: Array) -> void:
	var pd := GameState.get_planet_data(GameState.home_planet_seed)
	var esp: Vector2 = ProductionManager.get_global_energy_split()
	if esp.y > esp.x + 0.001:
		out.append(_row("warn:energy", "warn", "warning", _notice("energy_short", "title"),
			_notice("energy_short", "body"), _warning_target(pd, POIData.POIType.ENERGY)))
	var pp := GameState.get_planet(GameState.home_planet_seed)
	if pd != null and pp != null and pp.is_colonized:
		var mx := Economy.max_population(pd, pp)
		if mx > 0 and Economy.used_population(pd, pp) >= mx:
			out.append(_row("warn:housing", "warn", "warning", _notice("housing_full", "title"),
				_notice("housing_full", "body"), _warning_target(pd, POIData.POIType.RESIDENTIAL)))
	var over := Economy.over_capacity_resource()
	if not over.is_empty():
		out.append(_row("warn:over_capacity", "warn", "warning", _notice("storage_over_capacity", "title"),
			_notice("storage_over_capacity", "body", {"resource": Economy.display_name(over),
				"percent": roundi(Economy.STORAGE_OVER_CAPACITY_PENALTY * 100.0)}), _warning_target(pd, POIData.POIType.MINING)))
		return
	var full := false
	for id: String in Economy.PROCESSED:
		full = full or Economy.is_full(id)
	for r: Dictionary in Economy.RAW_TABLE:
		full = full or (Economy.is_mineral_discovered(r["id"]) and Economy.is_full(r["id"]))
	if full:
		out.append(_row("warn:storage", "warn", "warning", _notice("storage_full", "title"),
			_notice("storage_full", "body"), _warning_target(pd, POIData.POIType.MINING)))

func _warning_target(pd: PlanetData, district_type: POIData.POIType) -> Dictionary:
	if pd == null:
		return {}
	var city := ""
	for poi: POIData in pd.custom_pois:
		if poi.constructing or poi.is_orbital():
			continue
		if poi.poi_type == district_type:
			return {"loc": {"seed": pd.seed, "label": poi.label}}
		if city.is_empty() and poi.is_city():
			city = poi.label
	return {"loc": {"seed": pd.seed, "label": city}}

func _notice(event_id: String, part: String, tokens: Dictionary = {}) -> String:
	return Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, "notice.%s.%s" % [event_id, part], tokens)

# ── The panel ────────────────────────────────────────────────────────────────
func is_open() -> bool:
	return _layer != null and is_instance_valid(_layer)

func toggle() -> void:
	if is_open():
		close()
	else:
		open()

func close() -> void:
	if is_open():
		_layer.queue_free()
		_mark_seen()
	_layer = null

func open() -> void:
	if is_open() or NewsFeed.on_main_menu() or not ColonyTutorial.allows_ui("inbox"):
		return
	ColonyTutorial.note("inbox")
	AudioManager.play("click")
	_layer = CanvasLayer.new()
	_layer.layer = LAYER
	_layer.set_meta("left_panel_dropdown", true)   # the left panel's keys run it, Esc closes
	_layer.set_meta("inbox", true)   # LeftPanel.close_dropdowns leaves it be
	_layer.tree_exiting.connect(func() -> void: _mark_seen.call_deferred())
	get_tree().root.add_child(_layer)
	var catcher := Control.new()   # a click elsewhere closes it
	catcher.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	catcher.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			close())
	_layer.add_child(catcher)
	_refresh_panel(true)

func _refresh_panel(focus_first := false) -> void:
	if not is_open():
		return
	var old := _layer.get_node_or_null("Card")
	if old != null:
		_layer.remove_child(old)
		old.queue_free()
	var list_items := items()
	var card := PanelContainer.new()
	card.name = "Card"
	card.theme_type_variation = &"PopupCard"
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.custom_minimum_size = Vector2(W, 0)
	var col := VBoxContainer.new()
	col.add_theme_constant_override(&"separation", 6)
	card.add_child(col)
	var head := HBoxContainer.new()
	var t := Label.new()
	t.text = "NOTIFICATIONS"
	t.theme_type_variation = &"HeaderLabel"
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	var n := unread()
	var cnt := Label.new()
	cnt.text = ("%d new" % n) if n > 0 else ("%d" % list_items.size() if not list_items.is_empty() else "")
	cnt.theme_type_variation = &"SubLabel"
	head.add_child(cnt)
	col.add_child(head)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var list := VBoxContainer.new()
	list.add_theme_constant_override(&"separation", 4)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	col.add_child(scroll)
	var first: Control = null
	if list_items.is_empty():
		var none := Label.new()
		none.text = Narrative.ui("inbox.empty")
		none.theme_type_variation = &"SubLabel"
		list.add_child(none)
	var section := ""
	for e: Dictionary in list_items:
		var ent := e
		if String(e["kind"]) != section:
			section = String(e["kind"])
			var sh := Label.new()
			sh.text = Narrative.csv_text(Narrative.UI_CSV, "inbox." + section, {}, section.to_upper())
			sh.theme_type_variation = &"SubLabel"
			list.add_child(sh)
		var seen := GameState.story_flags.has("inbox_seen:" + String(e["id"]))
		var row := HBoxContainer.new()
		row.add_theme_constant_override(&"separation", 4)
		var li := ListItem.create(String(e["title"]).to_upper(), String(e["icon"]),
			Narrative.ui("inbox.new") if not seen else "", [], String(e["text"]))
		li.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if ColonyTutorial.is_simulation():
			var action: Dictionary = e.get("act", {})
			var enabled := action.has("course") and ColonyTutorial.allows_notification(String(action["course"]))
			row.add_child(li)
			list.add_child(row)
			if enabled:
				var pulse := create_tween().bind_node(li).set_loops()
				pulse.tween_property(li, "modulate", Color(1.5, 1.35, 1.10), 0.5)
				pulse.tween_property(li, "modulate", Color.WHITE, 0.5)
			else:
				li.modulate.a = 0.40
				li.mouse_filter = Control.MOUSE_FILTER_IGNORE
			li.pressed.connect(func() -> void:
				if enabled:
					AudioManager.play("click")
					activate(ent))
			if enabled and first == null:
				first = li
			continue
		li.pressed.connect(func() -> void:
			AudioManager.play("click")
			activate(ent))
		li.set_meta("key_remove", func() -> void:   # X / LB
			AudioManager.play("click")
			dismiss(String(ent["id"])))
		row.add_child(li)
		var x := IconButton.create("", "close", IconButton.Variant.DEFAULT)
		x.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		x.mouse_entered.connect(func() -> void:
			TooltipManager.show_tip(Narrative.ui("inbox.dismiss"), Narrative.csv_text(Narrative.TOOLTIPS_CSV, "tooltip.inbox.dismiss")))
		x.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
		x.pressed.connect(func() -> void:
			AudioManager.play("click")
			TooltipManager.hide_tip()
			dismiss(String(ent["id"])))
		row.add_child(x)
		list.add_child(row)
		if first == null:
			first = li
	# bottom right, just above the news bar (_fit_card places it)
	_layer.add_child(card)
	scroll.custom_minimum_size = Vector2(W - 24.0, 0.0)
	_fit_card(card, scroll, list)
	# wrapped row texts know their height only once laid out at the list's
	# width: fit again whenever the rows' size changes, and the next frame
	var fit_if_current := func() -> void:
		if not is_open() or not is_instance_valid(card) or card.get_parent() != _layer:
			return
		if is_instance_valid(scroll) and is_instance_valid(list):
			_fit_card(card, scroll, list)
	list.minimum_size_changed.connect(func() -> void: fit_if_current.call_deferred())
	get_tree().process_frame.connect(fit_if_current, CONNECT_ONE_SHOT)
	# the keys start on the first row (Esc / O / B goes back to where they were)
	if first != null and focus_first:
		var f := first
		(func() -> void:
			if not is_open() or not is_instance_valid(card) or card.get_parent() != _layer or not is_instance_valid(f):
				return
			for lp in get_tree().get_nodes_in_group(LeftPanel.GROUP):
				if lp is LeftPanel:
					(lp as LeftPanel)._nav_active = true
					(lp as LeftPanel)._set_nav_focus(f, false)
					break).call_deferred()
