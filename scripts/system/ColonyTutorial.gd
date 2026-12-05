class_name ColonyTutorial
extends RefCounted

# New colonies use this course. The old Guide still reads older saves.
const FLAG := "colony_tutorial"
const SIMULATION := "course:simulation"
const GRADUATED := "course:graduated"
const STARTER_PENDING := "colony:starter_pending"
const STARTER_ADVISOR := "colony:starter_advisor"
const START_RULES := "colony_start_rules"
const PLACEMENT_ASSIST := "course:placement_assist"
const BUILD_TARIFF_FLAG := "course:shared_building_tariff"
const STEP_ID := "course:step_id"
const LORE_GRAPH: VSMData = preload("res://resources/stories/i330_tutorial.tres")
const LEGACY_ENERGY_INDEX := 20
const FIRST_DIG := "vesyn_toppled_stones"
const FERRITE_SALE := 50.0
const CITY_HOUSING := 200
const CITY_LV2_HOUSING := 10000
const CAPITAL_UPGRADE_WORKERS := 3250
const STEPS := [
	"turn", "zoom", "city", "survey", "residential", "housing", "comms", "energy", "solar",
	"capital_2", "government", "advisor", "inbox", "housing_fill", "solar_fill", "commercial",
	"market", "residential_2", "housing_five", "city_2", "science", "lab", "energy_2", "solar_four",
	"mining", "production", "quarry", "overflow", "warehouse", "civilization",
	"processing", "factory", "first_goods", "wind", "turbine", "habitat_research", "remove_house",
	"habitat", "capital_3", "trade", "sell", "buy", "bureau", "dig", "dig_result", "bolo",
]
const SIM_STEPS := [
	"turn", "zoom", "scan", "cradle", "city", "city_marker", "capital_marker", "credits_read",
	"survey", "residential", "population_read", "housing",
	"comms", "energy", "energy_read", "solar", "capital_need", "capital_2", "government", "advisor",
	"housing_fill", "solar_fill", "commercial", "market", "market_pop_read", "residential_need", "residential_2",
	"housing_five", "city_need", "city_2", "science", "science_read", "lab", "energy_need", "energy_2", "solar_four",
	"mining", "production", "quarry", "overflow", "ferrite_read", "warehouse", "warehouse_read", "civilization", "type_read",
	"processing", "factory", "first_goods", "wind", "wind_lens_open", "wind_lens_close", "turbine",
	"energy_after_wind", "habitat_research", "remove_need", "remove_house",
	"habitat", "bureau_need", "trade", "sell", "buy", "bureau", "excavation_intro", "graduation", "manual",
]
const DISTRICTS := {
	"city": DistrictDef.Type.CITY, "residential": DistrictDef.Type.RESIDENTIAL,
	"energy": DistrictDef.Type.GENERATOR, "commercial": DistrictDef.Type.COMMERCIAL,
	"science": DistrictDef.Type.SCIENCE, "production": DistrictDef.Type.MINING,
}
const BUILDINGS := {
	"survey": ["survey_office", "city", 1], "housing": ["low_rise_housing", "residential", 1],
	"comms": ["communications_station", "city", 1], "solar": ["solar_panel", "energy", 1],
	"government": ["government_building", "city", 1],
	"housing_fill": ["low_rise_housing", "residential", 3], "solar_fill": ["solar_panel", "energy", 3],
	"market": ["commercial", "commercial", 1], "housing_five": ["low_rise_housing", "residential", 5],
	"solar_four": ["solar_panel", "energy", 4], "lab": ["field_observatory", "science", 1],
	"quarry": ["surface_quarry", "production", 1], "warehouse": ["warehouse", "production", 1],
	"factory": ["refinery", "production", 1],
	"habitat": ["residential", "residential", 1], "bureau": ["archaeology_bureau", "city", 1],
}
const DISTRICT_LEVELS := {"capital_2": ["city", 2], "residential_2": ["residential", 2],
	"energy_2": ["energy", 2], "capital_3": ["city", 3]}
const RESEARCH := {"mining": "start_production", "civilization": "civilization_studies",
	"processing": "processing_basics", "habitat_research": "neighborhood_building",
	"trade": "trade_access"}
const LENSES := {"residential": "residential", "energy": "energy", "commercial": "commercial",
	"science": "science", "production": "production"}
const INSPECTIONS := {"population_read": "population", "market_pop_read": "population",
	"credits_read": "credits", "science_read": "science",
	"energy_read": "energy", "energy_after_wind": "energy", "ferrite_read": "ferrite",
	"warehouse_read": "ferrite", "type_read": "type", "bureau_need": "bureau"}
static var _inspection_step := ""

static func active() -> bool:
	return bool(GameState.story_flags.get(FLAG, false)) and GameState.tutorial_step != "done" \
		and not GameState.showcase_mode

static func is_simulation() -> bool:
	return GameState.story_flags.has(SIMULATION) and not GameState.showcase_mode

static func _steps() -> Array:
	return SIM_STEPS if is_simulation() else STEPS

static func ferrite_sale() -> float:
	return TradePanel.lot("ferrite") if is_simulation() else FERRITE_SALE

static func runs_cycle(def: BuildingDef) -> bool:
	return def.inputs.is_empty() or (step() == "first_goods" and def.building_id == "refinery")

static func course_build_site(pd: PlanetData, poi: POIData) -> bool:
	if not is_simulation() or not acknowledged():
		return false
	if step() == "bureau_need":
		return poi != null and poi.is_city()
	var spec := _building_for_step(pd, step())
	return not spec.is_empty() and poi == host(pd, spec[1])

static func clock_runs() -> bool:
	if not is_simulation():
		return true
	if NewsFeed.on_main_menu() or not acknowledged():
		return false
	if step() == "first_goods":
		return Trade.stock("goods") < 1.0
	var pd := GameState.get_home_planet()
	if pd == null:
		return false
	var pp := GameState.get_planet(pd.seed)
	if not pp.district_upgrading.is_empty() or not pp.city_upgrading.is_empty():
		return true
	for poi: POIData in pd.custom_pois:
		if poi.constructing:
			return true
	for entry: Dictionary in pp.buildings:
		if entry.get("constructing", false):
			return true
	return false

static func placement_assisted() -> bool:
	return active() and bool(GameState.story_flags.get(PLACEMENT_ASSIST, true))

static func building_available(id: String) -> bool:
	return id not in ["survey_office", "communications_station", "government_building", "archaeology_bureau"] \
		or uses_start_rules()

static func uses_start_rules() -> bool:
	return bool(GameState.story_flags.get(START_RULES, false) or GameState.story_flags.get(FLAG, false))

static func facility_ready(id: String) -> bool:
	return not uses_start_rules() or GameState.has_finished_building(GameState.home_planet_seed, id)

## Older guided starts sometimes placed their Energy District on Tundra.
static func allows_legacy_wind_site(pd: PlanetData, poi: POIData) -> bool:
	return pd != null and pd.seed == GameState.home_planet_seed and active() \
		and not GameState.story_flags.has(PLACEMENT_ASSIST) and step() in ["wind", "turbine"] \
		and poi == host(pd, "energy") and float(poi.site_features.get("terrain_tundra", 0.0)) >= 1.0

static func seed_label(seed: int) -> String:
	if seed == SessionPrep.tutorial_seed() and seed == GameState.home_planet_seed \
			and GameState.story_flags.get(FLAG, false):
		return SessionPrep.TUTORIAL_SEED_CODE
	return str(seed)

static func city_housing(pd: PlanetData, poi: POIData, pp: PlanetProgress) -> float:
	var capacity := Balance.cfg.city_base_pop
	if GameState.story_flags.get(FLAG, false) and pd.seed == GameState.home_planet_seed and poi == host(pd, "city"):
		capacity = CITY_LV2_HOUSING if Leveling.city_level(pp, poi) >= 2 else CITY_HOUSING
	return capacity * Economy.income_multiplier(Economy.POPULATION)

## Progress was saved as a list index before the Science and Energy steps moved.
static func migrate_progress(flags: Dictionary) -> void:
	if flags.has(SIMULATION) and flags.get(STEP_ID) == "graduation" and not flags.has("course:action:excavation_intro"):
		flags[STEP_ID] = "bureau"
		flags["course:confirmed"] = false
	if not flags.has("course:index"):
		return
	var old_index := clampi(int(flags["course:index"]), 0, STEPS.size() - 1)
	flags.erase("course:index")
	if flags.has(STEP_ID):
		return
	var saved_step := String(STEPS[old_index])
	match old_index - LEGACY_ENERGY_INDEX:
		0, 1:
			saved_step = "science"
			flags["course:confirmed"] = false
		2: saved_step = "science"
		3: saved_step = "lab"
	flags[STEP_ID] = saved_step

static func index() -> int:
	return maxi(0, _steps().find(GameState.story_flags.get(STEP_ID, "turn")))

static func step() -> String:
	return _steps()[index()]

static func reached(id: String) -> bool:
	if not active():
		return true
	var target := _steps().find(id)
	return target >= 0 and index() >= target

static func acknowledged() -> bool:
	return bool(GameState.story_flags.get("course:confirmed", false))

static func note(id: String) -> void:
	if active() and step() == id and acknowledged():
		GameState.story_flags["course:action:" + id] = true

static func _noted(id: String) -> bool:
	return bool(GameState.story_flags.get("course:action:" + id, false))

static func inspect_tip(resource: String, entered: bool) -> void:
	if not is_simulation() or not acknowledged() or INSPECTIONS.get(step(), "") != resource:
		return
	if entered:
		_inspection_step = step()
	elif _inspection_step == step():
		note(step())
		_inspection_step = ""

static func note_city_panel() -> void:
	if is_simulation() and acknowledged() and LENSES.has(step()):
		GameState.story_flags["course:city:" + step()] = true

static func city_panel_seen() -> bool:
	return bool(GameState.story_flags.get("course:city:" + step(), false))

static func lens_selected() -> bool:
	var role := String(LENSES.get(step(), ""))
	return role != "" and GameState.story_flags.has("course:lens:" + role)

static func _briefing_key(id: String, part: String) -> String:
	return "course:briefed:%s:%s" % [id, part]

static func district_briefed(part: String) -> bool:
	return not is_simulation() or GameState.story_flags.has(_briefing_key(step(), part))

static func _district_briefing(view: Node, id: String) -> bool:
	if not LENSES.has(id) or not city_panel_seen():
		return false
	var part := "build" if lens_selected() else "lens"
	if district_briefed(part):
		return false
	Narrative.play("simulation_district_" + part, {
		"id": "course:district:%s:%s" % [id, part],
		"lines": _district_briefing_lines(id, part), "once": false,
		"on_done": func(_exit: String) -> void:
			if step() == id and is_instance_valid(view):
				GameState.story_flags[_briefing_key(id, part)] = true
				view.call("_refresh_colony_course")
				GameState.save()})
	return true

static func _district_briefing_lines(id: String, part: String) -> Array:
	var role := String(LENSES[id])
	var tokens := {"district": Narrative.ui("course.district." + id),
		"lens": Narrative.ui("lens." + role)}
	var branch := "assisted" if placement_assisted() else "unassisted"
	if id == "commercial" and part == "lens":
		branch = "commercial"
	return _course_lines("simulation_district_" + part, [branch], tokens)

static func brief_district_placement(place: Callable) -> void:
	var id := step()
	if not is_simulation() or not LENSES.has(id) or district_briefed("place"):
		place.call()
		return
	Narrative.play("simulation_district_place", {
		"id": "course:district:%s:place" % id, "lines": _district_briefing_lines(id, "place"), "once": false,
		"on_done": func(_exit: String) -> void:
			if step() == id and place.is_valid():
				GameState.story_flags[_briefing_key(id, "place")] = true
				place.call()})

static func permits_lens_input(role: String) -> bool:
	if not is_simulation():
		return true
	if not acknowledged():
		return false
	match step():
		"wind_lens_open": return role == "energy"
		"wind_lens_close": return role.is_empty()
	return (LENSES.has(step()) and city_panel_seen() and district_briefed("lens")
		and not lens_selected() and LENSES[step()] == role)

static func panel_target(pd: PlanetData) -> POIData:
	var id := step()
	if id in ["housing_fill", "solar_fill"] and not _noted(id):
		return null
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		return host(pd, building[1])
	if DISTRICT_LEVELS.has(id):
		return host(pd, DISTRICT_LEVELS[id][0])
	if id in ["residential_need", "remove_need", "remove_house"]:
		return host(pd, "residential")
	if id == "energy_need":
		return host(pd, "energy")
	if id in ["city_marker", "capital_marker", "city_need", "city_2", "capital_need", "bureau_need"] or LENSES.has(id):
		return host(pd, "city")
	return null

static func wants_capital() -> bool:
	return step() in ["capital_marker", "survey", "comms", "government", "capital_need", "capital_2", "bureau_need", "bureau"]

static func allows_panel_pick(pd: PlanetData, poi: POIData, capital: bool, reopening := false) -> bool:
	if not is_simulation():
		return true
	if not acknowledged() or poi == null or poi != panel_target(pd):
		return false
	if poi.is_city() and capital != wants_capital():
		return false
	if not LENSES.has(step()):
		return true
	if step() == "commercial" and not _noted("commercial"):
		return false
	return reopening or not city_panel_seen()

static func lens_open(role: String) -> bool:
	if role.is_empty():
		return true
	if not facility_ready("survey_office"):
		return false
	return not active() or not LENSES.values().has(role) or reached(String(LENSES.find_key(role)))

static func note_lens(role: String) -> bool:
	if not active() or not acknowledged() or LENSES.get(step(), "") != role or role.is_empty():
		return false
	var key := "course:lens:" + role
	if GameState.story_flags.has(key):
		return false
	GameState.story_flags[key] = true
	return true

static func permits_district(id: int) -> bool:
	if not active():
		return true
	var current := step()
	if not acknowledged() or not DISTRICTS.has(current) or int(DISTRICTS[current]) != id:
		return false
	if LENSES.has(current) and not GameState.story_flags.has("course:lens:" + String(LENSES[current])):
		return false
	if is_simulation() and LENSES.has(current) and (not city_panel_seen() or not district_briefed("build")):
		return false
	return current != "commercial" or _noted("commercial")

static func permits_research(id: String) -> bool:
	return not active() or (acknowledged() and research_for_step(step()) == id)

static func research_for_step(id: String) -> String:
	if id == "wind":
		return "wind_power" if _grid_building(GameState.get_home_planet()) == "wind_turbine" else "solar_matrix"
	return String(RESEARCH.get(id, ""))

static func allows_ui(which: String) -> bool:
	if is_simulation():
		match which:
			"tree": return acknowledged() and not research_for_step(step()).is_empty()
			"trade": return acknowledged() and step() in ["sell", "buy"]
			"companions": return acknowledged() and step() == "advisor"
			"inbox": return acknowledged() and step() in ["housing_fill", "solar_fill", "commercial"] and not _noted(step())
		return false
	if not active():
		if which == "companions":
			return facility_ready("government_building")
		if which == "inbox" or which == "log":
			return facility_ready("communications_station")
		return true
	match which:
		"tree": return reached("energy_2")
		"trade": return reached("sell")
		"companions": return reached("advisor")
		"inbox": return reached("housing_fill") if is_simulation() else reached("inbox")
		"log": return reached("bolo")
	return false

static func resource_open(id: String) -> bool:
	if not active():
		return true
	match id:
		"credits": return true
		"population":
			if is_simulation() and step() in ["residential", "population_read"]:
				var site := host(GameState.get_home_planet(), "residential")
				return site != null and not site.constructing
			return reached("housing")
		"energy": return reached("energy")
		"science": return reached("science_read") if is_simulation() else reached("lab")
		"raw": return reached("quarry")
		"goods": return reached("factory")
	return false

static func host(pd: PlanetData, kind: String) -> POIData:
	if pd == null:
		return null
	for p: POIData in pd.custom_pois:
		if p.is_orbital():
			continue
		if p.is_city() and kind == "city":
			return p
		var def := ProductionManager.district_def(p)
		if def != null and def.id == DISTRICTS.get(kind, -1):
			return p
	return null

static func count(pp: PlanetProgress, poi: POIData, id: String, finished := false) -> int:
	if pp == null or poi == null:
		return 0
	var n := 0
	for b: Dictionary in pp.buildings_in_district(poi.label):
		if b.get("building_id", "") == id and (not finished or not b.get("constructing", false)):
			n += int(b.get("amount", 1))
	return n

static func _grid_building(pd: PlanetData) -> String:
	var energy := host(pd, "energy")
	var turbine := BuildingDef.find("wind_turbine")
	if energy != null and turbine != null and turbine.site_block_reason(energy, pd).is_empty():
		return "wind_turbine"
	return "solar_matrix"

static func _building_for_step(pd: PlanetData, id: String) -> Array:
	if id == "turbine":
		return [_grid_building(pd), "energy", 1]
	return BUILDINGS.get(id, [])

static func build_limit(pd: PlanetData, poi: POIData, id: String) -> int:
	if not active():
		return 999
	var spec := _building_for_step(pd, step())
	if not acknowledged() or spec.is_empty() or spec[0] != id or poi == null or poi != host(pd, spec[1]):
		return 0
	if step() in ["housing_fill", "solar_fill"] and not _noted(step()):
		return 0
	return maxi(0, int(spec[2]) - count(GameState.get_planet(pd.seed), poi, id))

static func permits_remove(entry: Dictionary) -> bool:
	return not active() or (step() == "remove_house" and acknowledged() and not _noted("remove_house") \
		and entry.get("building_id", "") == "low_rise_housing" and not entry.get("constructing", false))

static func permits_level(pd: PlanetData, poi: POIData, city_level: bool) -> bool:
	if not active():
		return true
	if not acknowledged():
		return false
	var pp := GameState.get_planet(pd.seed)
	if city_level:
		return step() == "city_2" and Leveling.city_level(pp, poi) == 1
	var spec: Array = DISTRICT_LEVELS.get(step(), [])
	return not spec.is_empty() and poi == host(pd, spec[0]) \
		and int(pp.district_levels.get(poi.label, 1)) < int(spec[1])

static func trade_limit(id: String, selling: bool, quantity: float) -> float:
	if not active():
		return quantity
	if not acknowledged():
		return 0.0
	if is_simulation():
		return quantity if ((step() == "sell" and selling and id == "ferrite") \
			or (step() == "buy" and not selling and id == "goods")) else 0.0
	if step() == "sell" and selling and id == "ferrite":
		return minf(quantity, maxf(0.0, ferrite_sale() - _trade_amount("sell", id)))
	if step() == "buy" and id == "goods":
		if not selling:
			return minf(quantity, _goods_to_buy())
		if Trade.room(id) < 1.0 and _trade_amount("buy", id) <= 0.0:
			return minf(quantity, 2.0)
	return 0.0

static func _trade_amount(kind: String, id: String) -> float:
	var total := 0.0
	for e: Dictionary in GameState.trade_log:
		if e.get("kind") == kind and e.get("id") == id and e.get("source") == "manual":
			total += float(e.get("qty", 0.0))
	return total

static func _goods_to_buy() -> float:
	var pd := GameState.get_home_planet()
	var pp := GameState.get_planet(pd.seed) if pd != null else null
	var bought := _trade_amount("buy", "goods")
	return maxf(ceilf(_bureau_goods_target(pd, pp) - Trade.stock("goods")), 1.0 if bought <= 0.0 else 0.0)

static func _bureau_goods_target(pd: PlanetData, pp: PlanetProgress) -> float:
	var bureau_cost := _building_cost(pd, pp, BUILDINGS["bureau"])
	return float(bureau_cost.get(Economy.GOODS, 0.0)) + (0.0 if is_simulation() else 2.0)

static func trade_bureau_reserve(id: String) -> float:
	if not is_simulation():
		return 0.0
	var pd := GameState.get_home_planet()
	if pd == null:
		return 0.0
	var cost := _building_cost(pd, GameState.get_planet(pd.seed), BUILDINGS["bureau"])
	return float(cost.get(id, 0.0))

static func _building_cost(pd: PlanetData, pp: PlanetProgress, s: Array) -> Dictionary:
	var poi := host(pd, s[1])
	var b := BuildingDef.find(s[0])
	if poi == null or b == null:
		return {}
	var cost := Economy.building_full_cost(pp, b, poi.label, maxi(0, int(s[2]) - count(pp, poi, s[0])))
	if s[0] in ["wind_turbine", "solar_matrix"]:
		cost["goods"] = float(cost.get("goods", 0.0)) + float(b.inputs.get("goods", 0.0))
	elif s[0] == "residential":
		cost["goods"] = float(cost.get("goods", 0.0)) + (1.0 if is_simulation() else 2.0)
	elif s[0] == "refinery":
		cost["ferrite"] = float(cost.get("ferrite", 0.0)) + float(b.inputs.get("ferrite", 0.0))
	return cost

static func _cost(pd: PlanetData, pp: PlanetProgress, id: String) -> Dictionary:
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		return _building_cost(pd, pp, building)
	if DISTRICTS.has(id):
		var parent := host(pd, "city")
		return DistrictDef.placement_full_cost(DistrictDef.find(DISTRICTS[id]), pd, parent.label if parent else "")
	if DISTRICT_LEVELS.has(id):
		return {"credits": Leveling.district_level_credits(int(DISTRICT_LEVELS[id][1]) - 1)}
	var research := research_for_step(id)
	if not research.is_empty():
		return {"science": SkillTree.get_next_cost(research)}
	match id:
		"city_2": return {"credits": Leveling.city_level_credits(2)}
		"bureau_need":
			var reserved := _building_cost(pd, pp, BUILDINGS["bureau"])
			if is_simulation():
				var goods_lot := TradePanel.lot("goods")
				var goods_qty := ceilf(_goods_to_buy() / goods_lot) * goods_lot
				var gap := Trade.buy_cost("goods", goods_qty) - Trade.sell_value("ferrite", ferrite_sale())
				reserved[Economy.CREDITS] = float(reserved.get(Economy.CREDITS, 0.0)) + maxf(0.0, gap)
			reserved.erase(Economy.GOODS)
			reserved["ferrite"] = float(reserved.get("ferrite", 0.0)) + ferrite_sale()
			return reserved
		"sell": return {} if is_simulation() else {"ferrite": ferrite_sale() + 4.0}
		"buy": return {} if is_simulation() else {"credits": Trade.buy_cost("goods", _goods_to_buy())}
		"first_goods": return {} if Trade.stock("goods") > 0.0 else {"ferrite": 4.0}
		"dig":
			var site := Excavations.find_site(FIRST_DIG)
			return Excavations.cost_of(site) if site != null else {}
		"bolo": return {"credits": GameState.early_appoint_cost()}
	return {}

static func _missing(cost: Dictionary) -> Dictionary:
	var short := {}
	for id: String in cost:
		var gap := float(cost[id]) - Economy.payable_amount(id)
		if gap > 0.0001:
			short[id] = gap
	return short

static func _done(pd: PlanetData, pp: PlanetProgress, id: String) -> bool:
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		var poi := host(pd, building[1])
		if id == "turbine":
			return count(pp, poi, "wind_turbine", true) > 0 or count(pp, poi, "solar_matrix", true) > 0
		return count(pp, poi, building[0], true) >= int(building[2])
	if DISTRICTS.has(id):
		var poi := host(pd, id)
		return poi != null and not poi.constructing
	if DISTRICT_LEVELS.has(id):
		var s: Array = DISTRICT_LEVELS[id]
		var poi := host(pd, s[0])
		return poi != null and int(pp.district_levels.get(poi.label, 1)) >= int(s[1])
	var research := research_for_step(id)
	if not research.is_empty():
		return SkillTree.is_unlocked(research)
	match id:
		"scan": return GameState.is_scanned(pd.seed)
		"cradle": return PlanetTags.CRADLE in PlanetTags.traits_of(pd.seed)
		"energy_need":
			var energy := host(pd, "energy")
			return _noted(id) or (energy != null and int(pp.district_levels.get(energy.label, 1)) >= 2)
		"city_2":
			var city := host(pd, "city")
			return city != null and Leveling.city_level(pp, city) >= 2
		"advisor": return not GameState.active_advisor.is_empty()
		"first_goods": return Trade.stock("goods") >= 1.0
		"sell": return _trade_amount("sell", "ferrite") >= ferrite_sale()
		"buy":
			if is_simulation():
				return _trade_amount("buy", "goods") > 0.0 and Economy.can_pay(_building_cost(pd, pp, BUILDINGS["bureau"]))
			return _trade_amount("buy", "goods") > 0.0 and Trade.stock("goods") >= _bureau_goods_target(pd, pp)
		"dig": return GameState.excavations_digging.has(FIRST_DIG) or Excavations.is_done(FIRST_DIG)
		"dig_result": return Excavations.is_done(FIRST_DIG) and GameState.unlocked_advisors.has("bolo")
		"bolo": return GameState.active_advisor == "bolo"
	return _noted(id)

static func tick(view: Node) -> void:
	if not active() or not is_instance_valid(view) or not view.has_method("_maybe_require_first_city") \
			or Narrative.is_busy() or view.get_tree().paused:
		return
	var pd := GameState.get_home_planet()
	if pd == null:
		return
	var pp := GameState.get_planet(pd.seed)
	var id := step()
	var building := _building_for_step(pd, id)
	if is_simulation() and id == "excavation_intro" and not _noted(id) \
			and not bool(view.call("_focus_course_excavation")):
		return
	if id == "turn" and not acknowledged() and not is_simulation() and not Narrative.has_played("opening_arrival"):
		var opening: Array = Narrative.scene_lines("opening_arrival")
		if not opening.is_empty():
			Narrative.play("opening_arrival", {"id": "opening_arrival", "lines": opening, "pause": false})
			return
	if id == "dig_result" and Excavations.is_done(FIRST_DIG) and GameState.bolo_intro_route.is_empty():
		Excavations.play_bolo_excavation()
		return
	# An older save can already be at construction after buying only Wind Power.
	if id == "turbine" and not _done(pd, pp, id) and not SkillTree.is_unlocked(research_for_step("wind")):
		GameState.story_flags[STEP_ID] = "wind"
		GameState.story_flags["course:confirmed"] = false
		view.call("_refresh_colony_course")
		GameState.save()
		return
	# A previously confirmed construction step was funded at the old price.
	if acknowledged() and not building.is_empty() and not GameState.story_flags.has(BUILD_TARIFF_FLAG):
		if not _done(pd, pp, id) and not _missing(_cost(pd, pp, id)).is_empty():
			GameState.story_flags["course:confirmed"] = false
		GameState.story_flags[BUILD_TARIFF_FLAG] = true
		GameState.save()
	var already_built := id in ["energy_2", "solar_four"] and _done(pd, pp, id)
	if acknowledged() or already_built:
		if is_simulation() and _district_briefing(view, id):
			return
		if is_simulation() and id == "manual" and _noted(id):
			GameState.finish_tutorial_simulation.call_deferred()
			return
		if already_built or _done(pd, pp, id):
			if not is_simulation() and id == "mining" and SkillTreeView.is_open:
				return
			if id == "bolo":
				for event: String in ["city_founded", "building_completed", "research_completed", "excavation_ready"]:
					GameState.story_flags["bark:" + event] = true
				GameState.tutorial_step = "done"
				SettingsManager.tutorial_ever_done = true
				SettingsManager.save_settings()
				GameState._complete_advisor_roster()
				NewsFeed.post_story("first_government_handover")
			else:
				if is_simulation():
					_advance_simulation(view, pd, pp, id)
					return
				GameState.story_flags[STEP_ID] = STEPS[index() + 1]
				GameState.story_flags["course:confirmed"] = false
			if id == "buy" and TradePanel.is_open:
				HUDManager.toggle_trade_panel()
			if not research_for_step(id).is_empty() and SkillTreeView.is_open:
				HUDManager._try_close_skill_tree()
			view.call("_refresh_colony_course")
			_play_completion_line(id)
			GameState.save()
			return
		_open_action(view, id)
		return
	var lines := _dialogue_lines(pd, pp, id)
	if lines.is_empty():
		lines = [["", id.replace("_", " ").capitalize()]]
	var short := _missing(_cost(pd, pp, id))
	if not is_simulation() and not short.is_empty():
		var supplies := _course_lines("tutorial_supplies", [_supply_branch(id)])
		if not supplies.is_empty():
			supplies[0][1] += "\n" + Narrative.amounts_text(short)
			lines.append_array(supplies)
	Narrative.play("colony_tutorial", {"id": "course:" + id, "lines": lines, "once": false,
		"continue_reward": func() -> Dictionary: return _missing(_cost(pd, pp, id)) if is_simulation() else {},
		"on_done": func(_exit: String) -> void:
			if not active() or step() != id:
				return
			_fund(pd, pp, id)
			GameState.story_flags[BUILD_TARIFF_FLAG] = true
			GameState.story_flags["course:confirmed"] = true
			if is_simulation() and is_instance_valid(view):
				view.call("_refresh_colony_course")
			GameState.save()
			_open_action(view, id)
			_focus_action(view, pd, id)})

static func _fund(pd: PlanetData, pp: PlanetProgress, id: String) -> void:
	var supplies := _missing(_cost(pd, pp, id))
	for resource: String in supplies:
		Economy.add(resource, float(supplies[resource]))
	if not is_simulation() and not supplies.is_empty():
		Narrative.log_event(Narrative.ui("log.tutorial_supplies", {"amounts": Narrative.amounts_text(supplies)}))

static func _advance_simulation(view: Node, pd: PlanetData, pp: PlanetProgress, id: String) -> void:
	if id == "buy" and TradePanel.is_open:
		HUDManager.toggle_trade_panel()
	if not research_for_step(id).is_empty():
		if SkillTreeView.is_open:
			HUDManager._try_close_skill_tree()
			return
		if not bool(view.call("_course_research_return_ready")):
			return
	if id in ["capital_need", "city_need", "residential_need", "remove_need", "energy_need", "city_marker", "capital_marker"] \
			and not bool(view.call("_course_panel_read", id)):
		return
	if _play_course_story(id):
		return
	var next_id: String = SIM_STEPS[index() + 1]
	if next_id == "wind_lens_open" and _grid_building(pd) != "wind_turbine":
		next_id = "turbine"
	var lines := _simulation_result_lines(pd, pp, id)
	var gives_instruction := lines.is_empty() and not _missing(_cost(pd, pp, next_id)).is_empty()
	if gives_instruction:
		lines = _dialogue_lines(pd, pp, next_id)
	var advance := func(_exit: String) -> void:
		if not is_simulation() or step() != id:
			return
		_fund(pd, pp, next_id)
		GameState.story_flags[STEP_ID] = next_id
		GameState.story_flags["course:confirmed"] = next_id == "manual" or (gives_instruction and not lines.is_empty())
		if is_instance_valid(view):
			view.call("_refresh_colony_course")
		GameState.save()
	if lines.is_empty():
		advance.call("")
		return
	Narrative.play("colony_tutorial", {"id": "course:result:" + id, "lines": lines, "once": false,
		"continue_reward": func() -> Dictionary: return _missing(_cost(pd, pp, next_id)),
		"on_done": advance})

static func _simulation_result_lines(pd: PlanetData, pp: PlanetProgress, id: String) -> Array:
	if id in ["city", "factory"]:
		return []
	if id == "advisor":
		return Narrative.scene_lines("advisor_appointment", [GameState.active_advisor])
	var branches: Array = []
	var tokens := {}
	match id:
		"solar", "solar_fill", "turbine":
			var power := ProductionManager.get_global_energy_split()
			branches.append(_grid_branch(power))
			tokens["energy_margin"] = Economy.fmt(absf(power.x - power.y))
		"housing_fill":
			var free_workers := Economy.free_population(pd, pp)
			branches.append("housing_short" if free_workers < 0 else "housing_covered")
			tokens["worker_gap"] = Economy.fmt(absf(free_workers))
	return _course_lines("tutorial_done_" + id, branches, tokens)

static func _grid_branch(power: Vector2) -> String:
	return "grid_deficit" if power.y > power.x + 0.001 else "grid_covered"

static func _play_course_story(step_id: String) -> bool:
	if not LORE_GRAPH.occurrences.has(step_id):
		return false
	var scene_id := "course:lore:" + step_id
	if Narrative.has_played(scene_id):
		return false
	if Narrative.is_pending(scene_id):
		return true
	return Narrative.play(scene_id, {"graph": LORE_GRAPH, "entry": step_id, "advisor": _course_advisor(),
		"on_done": func(ending: String) -> void:
			GameState.story_flags[scene_id] = ending
			GameState.save()})

static func _course_advisor() -> String:
	var advisor := GameState.active_advisor
	return advisor if reached("advisor") and advisor in AdvisorChoice.IDS else ""

static func _course_lines(scene: String, branches: Array = [], tokens: Dictionary = {}) -> Array:
	return Narrative.scene_lines(scene, branches, tokens, "", _course_advisor())

static func _dialogue_lines(pd: PlanetData, pp: PlanetProgress, id: String) -> Array:
	var branches: Array = []
	var tokens := {}
	match id:
		"turn", "zoom", "survey", "capital_2", "city_2", "energy_2", "trade", "factory", "city", "mining", "buy", "bureau":
			if is_simulation():
				var simulation_lines := _course_lines("simulation_" + id)
				if not simulation_lines.is_empty():
					return simulation_lines
			if id == "city":
				branches.append("assisted" if placement_assisted() else "unassisted")
		"inbox", "bolo":
			branches.append("mother_superior" if GameState.active_advisor == "mother_superior" else "high_father")
		"housing_fill", "market_pop_read":
			branches.append("housing_short" if Economy.free_population(pd, pp) < 0 else "housing_covered")
		"energy", "solar_fill":
			branches.append(_grid_branch(ProductionManager.get_global_energy_split()))
		"wind", "turbine":
			branches.append(_grid_building(pd))
		"overflow":
			tokens["capacity"] = Economy.fmt(Economy.cap("ferrite"))
		"first_goods":
			var factory := BuildingDef.find("refinery")
			tokens["ferrite_input"] = Economy.fmt(float(factory.inputs.get("ferrite", 4.0)))
		"sell":
			tokens["ferrite_sale"] = Economy.fmt(ferrite_sale())
			if is_simulation():
				return _course_lines("simulation_sell", [], tokens)
	if id == "buy" and Trade.room("goods") < 1.0:
		branches.append("goods_full")
	if is_simulation() and id == "first_goods":
		var batch := "batch_ready" if Trade.stock("goods") >= 1.0 else "batch_pending"
		return _course_lines("simulation_first_goods", [batch], tokens)
	if is_simulation() and id == "wind":
		var grid := _grid_branch(ProductionManager.get_global_energy_split())
		var wind_lines := _course_lines("simulation_grid_revisit", [grid])
		wind_lines.append_array(_course_lines("tutorial_wind", branches))
		return wind_lines
	if is_simulation() and LENSES.has(id):
		var simulation_lines := _course_lines("simulation_" + id, branches)
		if not simulation_lines.is_empty():
			return simulation_lines
	var lines := _course_lines("tutorial_" + id, branches, tokens)
	if is_simulation() and id == "housing_fill":
		var intro: Array = Narrative.scene_lines("tutorial_inbox", [GameState.active_advisor])
		intro.append_array(lines)
		return intro
	return lines

static func _play_completion_line(id: String) -> void:
	var scene := ""
	var branches: Array = []
	match id:
		"advisor":
			scene = "advisor_appointment"
			branches = [GameState.active_advisor]
		"housing_five":
			scene = "tutorial_settler_arrival"
			branches = ["after_housing_five"]
		"habitat":
			if not ProductionManager.has_running_facility("residential"):
				return
			scene = "tutorial_settler_arrival"
			branches = ["after_habitat"]
		"bolo":
			scene = "tutorial_bolo_handover"
	if not scene.is_empty():
		var lines := _course_lines(scene, branches)
		if not lines.is_empty():
			Narrative.play(scene, {"id": "course:completed:" + id, "lines": lines})

static func _supply_branch(id: String) -> String:
	if id == "factory":
		return "factory_shortfall"
	if id == "buy":
		return "trade_shortfall"
	if id == "bolo":
		return "handover_shortfall"
	if not research_for_step(id).is_empty():
		return "research_shortfall"
	return "missing_resources"

static func _focus_action(view: Node, pd: PlanetData, id: String) -> void:
	if is_simulation() or not is_instance_valid(view):
		return
	if id in ["housing_fill", "solar_fill", "commercial"]:
		Inbox.open()
		return
	var poi: POIData
	var building := _building_for_step(pd, id)
	if not building.is_empty():
		poi = host(pd, building[1])
	elif DISTRICT_LEVELS.has(id):
		poi = host(pd, DISTRICT_LEVELS[id][0])
	elif DISTRICTS.has(id) or id == "city_2":
		poi = host(pd, "city")
	if poi != null:
		view.call("_open_tutorial_district", poi.label, not building.is_empty() or DISTRICT_LEVELS.has(id))
	if id == "dig" or id == "dig_result":
		Inbox.open()

static func _open_action(view: Node, id: String) -> void:
	if not is_instance_valid(view):
		return
	match id:
		"scan": view.call("_open_course_scan")
		"cradle": view.call("_open_course_cradle")
		"city": view.call("_maybe_require_first_city")
		"excavation_intro": view.call("_aim_course_excavation")
		"graduation": note(id)
		"manual": view.call("_open_course_manual")
		"advisor":
			if not is_simulation():
				view.call("_choose_tutorial_advisor")
		"overflow":
			if not _noted("overflow"):
				var before := Trade.stock("ferrite")
				var delivery := maxf(2.0, 22.0 - before)
				GameState.add_resource("ferrite", delivery)
				var lost := before + delivery - Trade.stock("ferrite")
				if lost > 0.0001:
					NewsFeed.post_story("ferrite_overflow", {"lost_ferrite": Economy.fmt(lost)})
				note("overflow")

static func notifications() -> Array:
	if not active() or not allows_ui("inbox"):
		return []
	var pd := GameState.get_home_planet()
	if pd == null:
		return []
	var pp := GameState.get_planet(pd.seed)
	var rows: Array = []
	var housing := host(pd, "residential")
	var energy := host(pd, "energy")
	var city := host(pd, "city")
	if Economy.free_population(pd, pp) < 0 and housing != null:
		rows.append(_notification_row("population", "population", housing))
	var power := ProductionManager.get_global_energy_split()
	if power.y > power.x + 0.001 and energy != null:
		rows.append(_notification_row("energy", "energy", energy))
	if energy != null and not reached("commercial") and pp.slots_used_in_district(energy.label) < 3:
		rows.append(_notification_row("energy_slot", "energy", energy))
	if housing != null and not reached("solar_fill") and pp.slots_used_in_district(housing.label) < 3:
		rows.append(_notification_row("housing_slot", "population", housing))
	if city != null and not reached("market") and Leveling.city_district_count(pd, city) < 3:
		rows.append(_notification_row("city_slot", "city", city))
	return rows

static func _notification_row(id: String, icon: String, poi: POIData) -> Dictionary:
	var key := "notice.course." + id
	return {"id": "course:" + id, "kind": "warn", "icon": icon,
		"title": Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".title"),
		"text": Narrative.csv_text(Narrative.NOTIFICATIONS_CSV, key + ".body"),
		"act": {"course": id, "district": poi.label}}

static func allows_notification(id: String) -> bool:
	if is_simulation():
		match step():
			"housing_fill":
				var pd := GameState.get_home_planet()
				return pd != null and id == ("population" if Economy.free_population(pd, GameState.get_planet(pd.seed)) < 0 else "housing_slot")
			"solar_fill":
				var power := ProductionManager.get_global_energy_split()
				return id == ("energy" if power.y > power.x + 0.001 else "energy_slot")
			"commercial": return id == "city_slot"
		return false
	match step():
		"housing_fill": return id in ["population", "housing_slot"]
		"solar_fill": return id in ["energy", "energy_slot"]
		"commercial": return id == "city_slot"
	return true
