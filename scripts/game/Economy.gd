class_name Economy
extends RefCounted

## The game's economy in one place: resource definitions, the named raw
## resources found on each kind of body, conversion yields, population rules
## and planet-wide bonuses. Numbers here are first-pass balance values.
##
## Resource ids:
##   core       credits, energy (a flow: surplus or deficit, not stored), science,
##              population (per planet capacity)
##   processed  goods, fuel, rare_elements — made in Industrial districts from raw resources
##   raw        named resources (ferrite, moonstone, …) mined on specific body types

# ── Resource ids ──────────────────────────────────────────────────────────────
const CREDITS    := "credits"
const ENERGY     := "energy"
const SCIENCE    := "science"
const POPULATION := "population"
const GOODS      := "goods"
const FUEL       := "fuel"
const RARE       := "rare_elements"
## Building input/output key meaning "raw resources": a mine's output is split
## across the planet's raw resources; a converter's input takes the best raw in stock.
const RAW        := "raw"

const PROCESSED := [GOODS, FUEL, RARE]

## Display info for non-raw resources.
const INFO := {
	CREDITS:    {"name": "Credits",        "short": "credits",   "color": Color(1.0, 0.72, 0.20)},   # orange-gold: apart from Energy's yellow
	ENERGY:     {"name": "Energy",         "short": "⚡",   "color": Color(0.95, 0.88, 0.25)},
	SCIENCE:    {"name": "Science",        "short": "sci",  "color": Color(0.35, 0.65, 1.00)},
	POPULATION: {"name": "Population",     "short": "pop",  "color": Color(0.60, 0.95, 0.60)},
	GOODS:      {"name": "Consumer Goods", "short": "goods","color": Color(0.95, 0.60, 0.35)},
	FUEL:       {"name": "Fuel Rods",      "short": "fuel", "color": Color(0.55, 0.95, 0.85)},
	RARE:       {"name": "Rare Metals",  "short": "rare", "color": Color(0.80, 0.55, 1.00)},
}

## One colour per output family, taken from its resource's symbol, so a
## district, its buildings, its lens and its icon in the top bar all match.
## Production has no single resource: it uses the mining orange.
const PRODUCTION_COLOR := Color(1.0, 0.58, 0.28)

static func family_color(family: String) -> Color:
	match family:
		"energy":      return INFO[ENERGY]["color"]
		"residential": return INFO[POPULATION]["color"]
		"commercial":  return INFO[CREDITS]["color"]
		"science":     return INFO[SCIENCE]["color"]
		"production":  return PRODUCTION_COLOR
	return Color.WHITE

# ── Raw resources ────────────────────────────────────────────────────────────
## Named raw resources. `bodies` = planet types that carry it (empty = any),
## Which civilization opens a mineral follows its rarity: R1–2 Tip 0 (Ferrite,
## Moonstone), R3–4 Tip 1, R5–6 Tip 2 … R11–12 Tip 5 (see mineral_civ).
## Higher rarity converts into more processed goods (see yield_mult).
const RAW_TABLE := [
	{"id": "ferrite",     "name": "Ferrite",     "rarity": 1,  "color": Color(0.66, 0.58, 0.52), "bodies": [0, 1, 4]},
	{"id": "moonstone",   "name": "Moonstone",   "rarity": 2,  "color": Color(0.80, 0.84, 0.95), "bodies": [6]},
	{"id": "cinderite",   "name": "Cinderite",   "rarity": 3,  "color": Color(0.98, 0.45, 0.20), "bodies": [3]},
	{"id": "cryolite",    "name": "Cryolite",    "rarity": 4,  "color": Color(0.55, 0.88, 1.00), "bodies": [2]},
	{"id": "dune_quartz", "name": "Dune Quartz", "rarity": 5,  "color": Color(0.98, 0.82, 0.45), "bodies": [1]},
	{"id": "helion",      "name": "Helion",      "rarity": 6,  "color": Color(0.85, 0.70, 1.00), "bodies": [5]},
	{"id": "astralite",   "name": "Astralite",   "rarity": 7,  "color": Color(0.60, 0.98, 0.80), "bodies": [7]},
	{"id": "aurorium",    "name": "Aurorium",    "rarity": 8,  "color": Color(0.40, 1.00, 0.60), "bodies": [0, 2]},
	{"id": "xenite",      "name": "Xenite",      "rarity": 9,  "color": Color(0.30, 0.90, 1.00), "bodies": [5, 6]},
	{"id": "nyxium",      "name": "Nyxium",      "rarity": 10, "color": Color(0.60, 0.40, 0.95), "bodies": [3, 4]},
	{"id": "quantium",    "name": "Quantium",    "rarity": 11, "color": Color(1.00, 0.88, 0.30), "bodies": [7]},
	{"id": "singularite", "name": "Singularite", "rarity": 12, "color": Color(0.95, 0.30, 0.60), "bodies": []},
]

static func raw_info(id: String) -> Dictionary:
	for r: Dictionary in RAW_TABLE:
		if r["id"] == id:
			return r
	return {}

static func is_raw(id: String) -> bool:
	return not raw_info(id).is_empty()

## Balance multiplier for recurring output, shared by production and previews.
static func income_multiplier(id: String) -> float:
	var c: BalanceConfig = Balance.cfg
	var multiplier := 1.0
	match id:
		CREDITS:    multiplier = c.credits_income_mult
		SCIENCE:    multiplier = c.science_income_mult
		ENERGY:     multiplier = c.energy_income_mult
		POPULATION: multiplier = c.population_capacity_mult
		RAW:        multiplier = c.raw_income_mult
		GOODS:      multiplier = c.goods_income_mult
		FUEL:       multiplier = c.fuel_income_mult
		RARE:       multiplier = c.rare_income_mult
		_:
			if is_raw(id):
				multiplier = c.raw_income_mult
	return clampf(multiplier, 0.1, 10.0) if is_finite(multiplier) else 1.0

## Civilization type that can extract a mineral: two rarities per type.
static func mineral_civ(r: Dictionary) -> int:
	return int(floor((float(r["rarity"]) - 1.0) / 2.0))

## Raw resources a body yields to the current civilization (its mineral set by
## body type, gated by GameState.playable_content_type), lowest rarity first.
## Every one is extracted from anywhere on the body — no deposits or densities.
static func raw_for_body(pd: PlanetData) -> Array:
	var out: Array = []
	for r: Dictionary in RAW_TABLE:
		var bodies: Array = r["bodies"]
		if not bodies.is_empty() and not (int(pd.planet_type) in bodies):
			continue
		if mineral_civ(r) > GameState.playable_content_type:
			continue
		out.append(r)
	return out

## The body's minerals the player has discovered there (empty until a Production
## building or district has been completed on it — see GameState.discover_body_minerals).
static func discovered_raw_for_body(pd: PlanetData) -> Array:
	if pd == null or not GameState.is_body_surveyed(pd.seed):
		return []
	return raw_for_body(pd)

## True once the mineral has been discovered anywhere (its name, icon and price may show).
static func is_mineral_discovered(id: String) -> bool:
	return GameState.discovered_minerals.has(id)

## Processed output per unit for a raw input of this rarity: R1 = 1×, R2 = 1.75×,
## R3 = 2.5× … so better raw resources stretch further.
static func yield_mult(rarity: int) -> float:
	return 1.0 + 0.75 * float(maxi(rarity, 1) - 1)

static func display_name(id: String) -> String:
	if INFO.has(id):
		return INFO[id]["name"]
	var r := raw_info(id)
	return r.get("name", id.capitalize())

static func color_of(id: String) -> Color:
	if INFO.has(id):
		return INFO[id]["color"]
	var r := raw_info(id)
	return r.get("color", Color.WHITE)

# ── Number formatting ─────────────────────────────────────────────────────────
## Compact amount: 950, 12.5K, 3.40M, 1.20B.
static func fmt(v: float) -> String:
	var a := absf(v)
	if a >= 1_000_000_000.0: return "%.2fB" % (v / 1_000_000_000.0)
	if a >= 1_000_000.0:     return "%.2fM" % (v / 1_000_000.0)
	if a >= 10_000.0:        return "%.0fK" % (v / 1_000.0)
	if a >= 1_000.0:         return "%.1fK" % (v / 1_000.0)
	if a >= 10.0 or is_equal_approx(v, round(v)): return "%.0f" % v
	return "%.1f" % v

# ── Storage limits ────────────────────────────────────────────────────────────
## Every stored resource except Credits and Science has a cap (energy is a
## flow and isn't stored). Base caps here;
## buildings raise them with BuildingDef.storage = { resource_id: +amount }
## ("raw" there raises every raw resource's cap). Population's cap is the
## per-planet housing (max_population). Base caps come from the balance profile.
static func base_cap(key: String) -> float:
	var c: BalanceConfig = Balance.cfg
	match key:
		GOODS: return c.base_cap_goods
		FUEL:  return c.base_cap_fuel
		RARE:  return c.base_cap_rare
		RAW:
			if ColonyTutorial.active() and not ColonyTutorial.reached("civilization"):
				var pd := GameState.get_home_planet()
				var pp := GameState.get_planet(pd.seed) if pd != null else null
				if ColonyTutorial.count(pp, ColonyTutorial.host(pd, "production"), "warehouse", true) == 0:
					return 20.0
			return c.base_cap_raw   # per raw resource kind
	return 0.0

static var _cap_cache: Dictionary = {}
static var _cap_frame: int = -1
static var _over_capacity_frame: int = -1
static var _over_capacity_resource: String = ""
const STORAGE_OVER_CAPACITY_PENALTY := 0.10

static func is_capped(id: String) -> bool:
	return id != CREDITS and id != SCIENCE and id != POPULATION and id != ENERGY and id != ""

## Storage limit of a resource (INF when uncapped).
static func cap(id: String) -> float:
	if not is_capped(id):
		return INF
	var frame := Engine.get_process_frames()
	if frame != _cap_frame:
		_cap_frame = frame
		_cap_cache.clear()
	if _cap_cache.has(id):
		return _cap_cache[id]
	var key := RAW if is_raw(id) else id
	var total: float = 20.0 if id == "ferrite" and ColonyTutorial.is_simulation() \
		and not ColonyTutorial.reached("civilization") else base_cap(key)
	for pp: PlanetProgress in GameState._planet_progress.values():
		if not pp.is_colonized:
			continue
		for b: Dictionary in pp.buildings:
			if b.get("constructing", false):
				continue
			var def := BuildingDef.find(b.get("building_id", ""))
			if def != null and def.storage.has(key):
				total += float(def.storage[key]) * float(b.get("amount", 1))
		# Orbit districts with a storage package of their own (Orbital Production)
		var pd := GameState.get_planet_data(pp.planet_seed)
		if pd != null:
			for p: POIData in pd.custom_pois:
				if p.is_orbital() and not p.constructing:
					var ddef := DistrictDef.find_by_key(p.type_tag)
					if ddef != null and ddef.storage.has(key):
						total += float(ddef.storage[key])
	_cap_cache[id] = total
	return total

## Drops cached caps (call after buildings change mid-frame).
static func invalidate_caps() -> void:
	_cap_frame = -1
	invalidate_storage_stock()

static func invalidate_storage_stock() -> void:
	_over_capacity_frame = -1

## Existing stock can exceed a reduced cap. One affected resource is enough.
static func over_capacity_resource() -> String:
	var frame := Engine.get_process_frames()
	if frame == _over_capacity_frame:
		return _over_capacity_resource
	_over_capacity_frame = frame
	_over_capacity_resource = ""
	for id: String in GameState.global_resources:
		if (id in PROCESSED or is_raw(id)) and amount(id) > cap(id) + 0.0001:
			_over_capacity_resource = id
			break
	return _over_capacity_resource

static func storage_output_multiplier() -> float:
	return 1.0 if over_capacity_resource().is_empty() else 1.0 - STORAGE_OVER_CAPACITY_PENALTY

static func is_full(id: String) -> bool:
	return is_capped(id) and amount(id) >= cap(id) - 0.001

# ── Stock (stored resources) ──────────────────────────────────────────────────
## Credits and science keep their GameState properties (signals, HUD); every
## other stored resource lives in GameState.global_resources.

static func amount(id: String) -> float:
	match id:
		CREDITS: return GameState.credits
		SCIENCE: return GameState.science_points
	return float(GameState.global_resources.get(id, 0.0))

static func add(id: String, value: float) -> void:
	if value == 0.0:
		return
	match id:
		CREDITS: GameState.earn_credits(value)
		SCIENCE: GameState.add_science(value)
		_:       GameState.add_resource(id, value)

## Amount of raw resources in stock, summed over all kinds.
static func raw_total() -> float:
	var t := 0.0
	for r: Dictionary in RAW_TABLE:
		t += amount(r["id"])
	return t

# ── Site ─────────────────────────────────────────────────────────────────────
## What a district's base output is multiplied by: terrain × location, exact
## (playtest 07.11, KARARLAR §12: no rounding and no combined "Site" number for
## the player; Geography and Location show on their own).
static func site_mult(terrain: float, location: float) -> float:
	return maxf(1.0, terrain * location)

## "1x", "1.5x", "2x" …
static func mult_text(m: float) -> String:
	# two decimals when needed (12.11: neighbours step by 0.25x, "1.8x" for 1.75)
	var r := snappedf(m, 0.01)
	return ("%dx" % roundi(r)) if is_equal_approx(r, roundf(r)) else (String.num(r, 2) + "x")

## A change in a multiplier: "+0.25x", "−1x".
static func mult_delta_text(d: float) -> String:
	var r := snappedf(absf(d), 0.01)
	var num := ("%d" % roundi(r)) if is_equal_approx(r, roundf(r)) else String.num(r, 2)
	return ("+" if d >= 0.0 else "−") + num + "x"

# ── Costs ────────────────────────────────────────────────────────────────────
## Buildings already in a district make the next one there dearer
## (Balance.cfg.building_cost_growth each). The profile picks what counts: every
## building in the district, or only the same model. Districts don't affect each other.
static func building_cost(pp: PlanetProgress, def: BuildingDef, district_label: String) -> float:
	return float(building_full_cost(pp, def, district_label)[CREDITS])

## Named materials the first building of this model costs on top of credits
## (repeats grow like credits). Active models use their economic tier's package.
static func building_materials(def: BuildingDef) -> Dictionary:
	if def.retired and not def.build_materials.is_empty():
		return def.build_materials
	var c: BalanceConfig = Balance.cfg
	if def.is_wonder:
		return PlanetProgress.scale_mats(c.build_materials_tier3, BuildingDef.WONDER_TIER_MULTIPLIER)
	match def.econ_tier():
		0: return {}
		1: return c.build_materials_tier1
		2: return c.build_materials_tier2
		3: return c.build_materials_tier3
		4: return c.build_materials_tier4
	return {}

## Full price of `count` more of a model in a district: { "credits": Σ each
## unit's repeat price, material: Σ each unit's repeat amount, … }. Materials grow
## by the same repeat factor as credits (rounded up to whole units).
static func building_full_cost(pp: PlanetProgress, def: BuildingDef, district_label: String, count: int = 1) -> Dictionary:
	if ColonyTutorial.is_simulation() and def.building_id == "refinery":
		return {CREDITS: 273.0 * count, "ferrite": 55.0 * count}
	var c: BalanceConfig = Balance.cfg
	var owned := 0
	if pp != null:
		for b: Dictionary in pp.buildings_in_district(district_label):
			if c.building_counter_scope == "model" and String(b.get("building_id", "")) != def.building_id:
				continue
			owned += int(b.get("amount", 1))
	return building_repeat_cost(def, owned, count)

## Priced from the position in a district's build sequence, including prefabs.
static func building_repeat_cost(def: BuildingDef, owned: int, count: int = 1) -> Dictionary:
	var growth := Balance.cfg.building_cost_growth
	var base_credits := def.base_build_credits()
	var credits := 0.0
	for i in count:
		credits += roundf(Balance.geometric(base_credits, growth, owned + i))
	var out := {CREDITS: credits}
	var mats := building_materials(def)
	for id: String in mats:
		var total := 0.0
		for i in count:
			total += ceilf(Balance.geometric(float(mats[id]), growth, owned + i) - 0.0001)
		out[id] = total
	return out

## Stock of a resource for paying costs (credits and Science included).
static func payable_amount(id: String) -> float:
	match id:
		CREDITS: return GameState.credits
		SCIENCE: return GameState.science_points
	return amount(id)

## Why `cost` can't be paid ("" when it can), e.g. "Need 30 Ferrite".
static func cost_block(cost: Dictionary) -> String:
	var missing: Array[String] = []
	for id: String in cost:
		var need: float = float(cost[id])
		if need > 0.0 and payable_amount(id) + 0.0001 < need:
			missing.append("%s %s" % [fmt(need - payable_amount(id)), display_name(id)])
	if missing.is_empty():
		return ""
	var amounts := ", ".join(missing)
	return Narrative.csv_text(Narrative.UI_CSV, "economy.need", {"amounts": amounts}, "Need " + amounts)

static func can_pay(cost: Dictionary) -> bool:
	for id: String in cost:
		var need := float(cost[id])
		if need > 0.0 and payable_amount(id) + 0.0001 < need:
			return false
	return true

## Takes the whole cost, or nothing if any part is short.
static func pay(cost: Dictionary) -> bool:
	if not can_pay(cost):
		return false
	for id: String in cost:
		var v: float = float(cost[id])
		if v <= 0.0:
			continue
		match id:
			CREDITS: GameState.spend_credits(v)
			SCIENCE: GameState.spend_science(v)
			_:       GameState.consume_resource(id, v)
	return true

## Short cost text for plain labels: "450 credits // 30 Ferrite // 5 goods"
## (where icons can stand, PlanetaryView._cost_items / _full_cost_bb).
static func cost_text(cost: Dictionary) -> String:
	var parts: Array[String] = []
	if cost.has(CREDITS):
		parts.append("%s credits" % fmt(float(cost[CREDITS])))
	for id: String in cost:
		if id != CREDITS:
			parts.append("%s %s" % [fmt(float(cost[id])), INFO.get(id, {}).get("short", display_name(id))])
	return " // ".join(parts)

## How many of a model can be bought in a district now (slots, per-district
## limit and every part of the cost), up to `cap`.
static func max_buildable(pp: PlanetProgress, def: BuildingDef, poi: POIData, cap_n: int) -> int:
	var n := mini(cap_n, building_room(pp, def, poi))
	while n > 0 and not can_pay(building_full_cost(pp, def, poi.label, n)):
		n -= 1
	return maxi(n, 0)

## How many of `def` the district still has room for: free slots and the
## per-district / per-planet limits, the cost left out.
static func building_room(pp: PlanetProgress, def: BuildingDef, poi: POIData) -> int:
	if not def.facility_build_block(pp, poi).is_empty():
		return 0
	var free_slots: int = pp.district_slots(poi) - pp.slots_used_in_district(poi.label)
	var n := int(floor(float(free_slots) / float(maxi(def.slot_cost, 1))))
	if def.is_wonder:
		return clampi(n, 0, 1)
	if def.max_per_district > 0:
		var have := 0
		for b: Dictionary in pp.buildings_in_district(poi.label):
			if String(b.get("building_id", "")) == def.building_id:
				have += int(b.get("amount", 1))
		n = mini(n, def.max_per_district - have)
	if def.planet_cap() > 0:
		n = mini(n, def.planet_cap() - def.count_on_planet(pp))
	return maxi(n, 0)

# ── Population ────────────────────────────────────────────────────────────────
## Numbers come from the balance profile (Balance.cfg): every City houses
## city_base_pop before any Population buildings; founding and levelling
## districts cost population (see below); max_district_level caps districts.

## Population the k-th district of a City (0-based, Residential ones not
## counted) takes to found: base × (1 + step//k) — 3K, 4.5K, 6K … in "current".
static func district_found_pop(k: int) -> int:
	var c: BalanceConfig = Balance.cfg
	return int(round(c.district_found_pop_base * (1.0 + c.district_found_pop_step * float(k))))

## Founding order of a district among its City's non-Residential districts.
static func district_index(pd: PlanetData, poi: POIData) -> int:
	var k := 0
	for p: POIData in pd.custom_pois:
		if p == poi:
			return k
		if p.parent_city == poi.parent_city and not p.is_orbital() \
				and p.poi_type != POIData.POIType.RESIDENTIAL:
			k += 1
	return k

## Population a district occupies at `level` (founding + every level it has
## gained). Residential districts are housing: they never cost population.
static func district_pop_cost(poi: POIData, level: int, pd: PlanetData = null) -> int:
	if poi.poi_type == POIData.POIType.RESIDENTIAL:
		return 0
	var cost := 0
	if not poi.is_city():
		cost = district_found_pop(district_index(pd, poi)) if pd != null else district_found_pop(0)
	for l in range(1, level):
		cost += level_up_pop_for(poi, l)
	return cost

## Population a specific district's next level costs (0 for Residential).
static func level_up_pop_for(poi: POIData, level: int) -> int:
	if poi.poi_type == POIData.POIType.RESIDENTIAL:
		return 0
	if ColonyTutorial.is_simulation() and poi.is_city() and level == 1:
		return ColonyTutorial.CAPITAL_UPGRADE_WORKERS
	return level_up_pop(level)

## Work speed of a planet: 1 while population fits its housing; past that,
## production slows (like an energy deficit) down to 1 − Balance.cfg.pop_max_slowdown.
## Population may go negative — nothing is ever locked by it.
static func pop_speed(pd: PlanetData, pp: PlanetProgress) -> float:
	var used := used_population(pd, pp)
	if used <= 0:
		return 1.0
	var mx := max_population(pd, pp)
	if used <= mx:
		return 1.0
	return 1.0 - Balance.cfg.pop_max_slowdown * (1.0 - clampf(float(mx) / float(used), 0.0, 1.0))

## Population needed to found a district of this kind. Cities, orbital stations
## and Residential districts need none — housing must always be buildable, or a
## full planet could never grow again.
static func founding_pop(def: DistrictDef, pd: PlanetData = null, parent_city: String = "") -> int:
	if def != null and def.is_orbital:
		return def.own_workers   # an Orbit district's own workers (counted in world_used_population)
	if def == null or def.id == DistrictDef.Type.CITY \
			or def.id == DistrictDef.Type.RESIDENTIAL:
		return 0
	if pd == null:
		return district_found_pop(0)
	var k := 0
	for p: POIData in pd.custom_pois:
		if p.parent_city == parent_city and not p.is_orbital() and p.poi_type != POIData.POIType.RESIDENTIAL:
			k += 1
	return district_found_pop(k)

## Population needed to raise a district from `level` to `level + 1`:
## base × growth^(level−1) — 2K, 4K, 8K … in "current".
static func level_up_pop(level: int) -> int:
	var c: BalanceConfig = Balance.cfg
	return int(round(Balance.geometric(c.level_pop_base, c.level_pop_growth, maxi(level - 1, 0))))

## Population is one pool for the whole civilization (playtest 28.10: the Moon
## doesn't keep its own). These three answer for every colonised world
## together; `pd` / `pp` only say the caller has a world. Per world:
## world_max_population / world_used_population.
static var _pop_frame := -1
static var _pop_totals := Vector2i.ZERO   # (max, used)

static func _empire_pop() -> Vector2i:
	var f := Engine.get_process_frames()
	if f == _pop_frame:
		return _pop_totals
	var mx := 0
	var used := 0
	for pp: PlanetProgress in GameState._planet_progress.values():
		if not pp.is_colonized:
			continue
		var pd := GameState.get_planet_data(pp.planet_seed)
		mx += world_max_population(pd, pp)
		used += world_used_population(pd, pp)
	_pop_frame = f
	_pop_totals = Vector2i(mx, used)
	return _pop_totals

static func max_population(pd: PlanetData, pp: PlanetProgress) -> int:
	return _empire_pop().x if pd != null and pp != null else 0

static func used_population(pd: PlanetData, pp: PlanetProgress) -> int:
	return _empire_pop().y if pd != null and pp != null else 0

## Max population of one world: City housing + running Population buildings.
static func world_max_population(pd: PlanetData, pp: PlanetProgress) -> int:
	if pd == null or pp == null:
		return 0
	var total := 0.0
	for poi: POIData in pd.custom_pois:
		if poi.is_orbital():
			total += ProductionManager.district_base(pp, poi, POPULATION)   # the Orbit City's
			continue
		if poi.is_city() and not poi.constructing:   # a City houses nobody until it stands
			total += ColonyTutorial.city_housing(pd, poi, pp) * scope_bonus(pp, poi.label, POPULATION, pd)
		total += ProductionManager.district_base(pp, poi, POPULATION)   # bonus included
	for b: Dictionary in pp.buildings:
		if b.get("constructing", false):
			continue
		var def := BuildingDef.find(b.get("building_id", ""))
		if def == null or not def.outputs.has(POPULATION):
			continue
		var key := "%d:%s:%s" % [pp.planet_seed, b.get("district_id", ""), b.get("uid", "-1")]
		if ProductionManager.is_paused(key):
			continue   # starved of its upkeep (e.g. Goods) — houses nobody
		total += def.base_output(POPULATION) * float(b.get("amount", 1)) \
			* scope_bonus(pp, b.get("district_id", ""), POPULATION, pd) * _housing_mult()
	# Bolo's people, come up from below (narrative: bolo_surface_invitation)
	if GameState.bolo_people_joined and pd.seed == GameState.home_planet_seed:
		total += GameState.BOLO_PEOPLE
	return int(round(total))

## Population used on a planet: every district's founding + level costs
## (levels in progress count already) + the workers of every building
## (BuildingDef.pop_use; ones under construction count already).
static func world_used_population(pd: PlanetData, pp: PlanetProgress) -> int:
	if pd == null or pp == null:
		return 0
	var used := 0
	var nth := {}   # city label -> non-Residential districts counted so far (founding order)
	for poi: POIData in pd.custom_pois:
		if poi.is_orbital():
			used += orbit_district_pop(pp, poi)
			continue
		var lv: int = pp.district_levels.get(poi.label, 1)
		if pp.district_upgrading.has(poi.label):
			lv += 1
		if poi.poi_type == POIData.POIType.RESIDENTIAL:
			pass   # The Residential District itself has no founding or level workforce.
		elif poi.is_city():
			used += district_pop_cost(poi, lv, null)
		else:
			var k: int = nth.get(poi.parent_city, 0)
			nth[poi.parent_city] = k + 1
			used += district_found_pop(k)
			for l in range(1, lv):
				used += level_up_pop(l)
		if poi.is_city():
			used += Leveling.city_pop_cost(int(pp.city_levels.get(poi.label, 1)))
	for b: Dictionary in pp.buildings:
		var def := BuildingDef.find(b.get("building_id", ""))
		if def != null:
			used += def.pop_use() * int(b.get("amount", 1))
	return used

## An Orbit district's own population: its workers (§6.2) and the levels it
## has gained (levels in progress count already). The Orbit City: none.
static func orbit_district_pop(pp: PlanetProgress, poi: POIData) -> int:
	var d := DistrictDef.find_by_key(poi.type_tag)
	if d == null or d.is_orbit_city:
		return 0
	var lv: int = pp.district_levels.get(poi.label, 1)
	if pp.district_upgrading.has(poi.label):
		lv += 1
	var used := d.own_workers
	for l in range(1, lv):
		used += level_up_pop(l)
	return used

## Population allocated to one district: its founding + levels + building workers.
static func district_pop_used(pp: PlanetProgress, poi: POIData) -> int:
	var lv: int = pp.district_levels.get(poi.label, 1)
	var used := orbit_district_pop(pp, poi) if poi.is_orbital() \
		else district_pop_cost(poi, lv, GameState.get_planet_data(pp.planet_seed))
	for b: Dictionary in pp.buildings_in_district(poi.label):
		var def := BuildingDef.find(b.get("building_id", ""))
		if def != null:
			used += def.pop_use() * int(b.get("amount", 1))
	return used

## Housing one district provides: its base + its housing buildings (City base included).
static func district_housing(pd: PlanetData, pp: PlanetProgress, poi: POIData) -> int:
	var total := ProductionManager.district_base(pp, poi, POPULATION)
	if poi.is_city() and not poi.constructing:
		total += ColonyTutorial.city_housing(pd, poi, pp) * scope_bonus(pp, poi.label, POPULATION, pd)
	for b: Dictionary in pp.buildings_in_district(poi.label):
		if b.get("constructing", false):
			continue
		var def := BuildingDef.find(b.get("building_id", ""))
		if def != null and def.outputs.has(POPULATION):
			total += def.base_output(POPULATION) * float(b.get("amount", 1)) \
				* scope_bonus(pp, poi.label, POPULATION, pd) * _housing_mult()
	return int(round(total))

## Research bonus to housing built by buildings.
static func _housing_mult() -> float:
	var st = Engine.get_main_loop().root.get_node_or_null("SkillTree")
	return st.get_housing_mult() if st != null else 1.0

static func free_population(pd: PlanetData, pp: PlanetProgress) -> int:
	return max_population(pd, pp) - used_population(pd, pp)

# ── City & planet supports ───────────────────────────────────────────────────
## Integration decisions 29.10 §7.1: the five Capital supports
## (BuildingDef.planet_bonus = { resource_id: +fraction per building }) raise
## their own City's total — the Capital, its districts and every building there;
## the five Orbit districts (DistrictDef.planet_support) raise the whole
## planet's. Within one scale the fractions add up; the scales multiply:
## 100 × (1 + 0.20 City) × (1 + 0.10 planet) = 132. Applying the product to
## every contribution gives the same totals as applying it to the sums.
## Legacy planet_wide buildings (retired models in older saves) count at the
## planet scale.

## The City a district belongs to (its own id for a City), or "".
## Per-frame caches (bonus lookups run for every district, every frame).
static var _cache_frame: int = -1
static var _city_maps: Dictionary = {}     # planet seed -> { district label -> city label }
static var _bonus_cache: Dictionary = {}   # "seed|city|id" -> multiplier

## Drops this frame's support multipliers and the housing totals they affect.
static func invalidate_bonus_cache() -> void:
	_cache_frame = -1
	_pop_frame = -1

static func _frame_caches() -> void:
	var f := Engine.get_process_frames()
	if f != _cache_frame:
		_cache_frame = f
		_city_maps.clear()
		_bonus_cache.clear()
		_support_maps.clear()

static func city_key(pd: PlanetData, district_label: String) -> String:
	if pd == null:
		return ""
	_frame_caches()
	var m: Dictionary = _city_maps.get(pd.seed, {})
	if m.is_empty():
		for p: POIData in pd.custom_pois:
			m[p.label] = p.label if p.is_city() or p.parent_city == "" else p.parent_city
		_city_maps[pd.seed] = m
	return m.get(district_label, "")

## The selected colony trait for a resource or one of its named raw minerals.
static func colony_trait_for(id: String) -> Dictionary:
	var trait_def: Dictionary = SessionPrep.COLONY_TRAITS.get(GameState.colony_trait, {})
	if id == trait_def.get("resource", "") or id in trait_def.get("minerals", []):
		return trait_def
	return {}

## The bonus on one district's output. A mixed mineral yield only gets the
## bonus on the affected share of its total.
static func colony_trait_bonus(pd: PlanetData, district_label: String, id: String) -> float:
	var trait_def := colony_trait_for(id)
	if trait_def.is_empty() or pd == null:
		return 0.0
	var district := ProductionManager.district_def(ProductionManager.district_at(pd, district_label))
	if district == null or not (district.id in trait_def["districts"]):
		return 0.0
	if id != RAW:
		return SessionPrep.COLONY_TRAIT_BONUS
	var minerals := raw_for_body(pd)
	if minerals.is_empty():
		return 0.0
	var affected := 0
	for mineral: Dictionary in minerals:
		if mineral["id"] in trait_def["minerals"]:
			affected += 1
	return SessionPrep.COLONY_TRAIT_BONUS * float(affected) / float(minerals.size())

## Multiplier for `id` produced in `district_label`: local supports, companion
## effects and, where applicable, the colony's founding trait.
static func scope_bonus(pp: PlanetProgress, district_label: String, id: String, pd: PlanetData = null) -> float:
	if pd == null:
		pd = GameState.get_planet_data(pp.planet_seed)
	var city := city_key(pd, district_label)
	var ck := "%d|%s|%s" % [pp.planet_seed, city, id]
	if not _bonus_cache.has(ck):
		var advisor_mult := 1.0
		# The power and housing lessons use the same surplus with either advisor.
		if id not in [ENERGY, POPULATION] or not TutorialSites.uses_fixed_course(pd):
			advisor_mult = Excavations.global_mult(id)
		_bonus_cache[ck] = city_support(pp, city, id, pd) * planet_bonus(pp, id, pd) * advisor_mult
	return float(_bonus_cache[ck]) * (1.0 + colony_trait_bonus(pd, district_label, id))

## A world's supports, gathered once per frame: { "city": { city label:
## { id: +fraction } }, "planet": { id: +fraction } } (Capital supports, Orbit
## districts, legacy planet-wide buildings; traits are added in planet_bonus).
static var _support_maps: Dictionary = {}   # planet seed -> map, this frame

static func _supports(pp: PlanetProgress, pd: PlanetData) -> Dictionary:
	_frame_caches()
	if _support_maps.has(pp.planet_seed):
		return _support_maps[pp.planet_seed]
	var cities := {}
	var planet := {}
	for b: Dictionary in pp.buildings:
		if b.get("constructing", false):
			continue
		var def := BuildingDef.find(b.get("building_id", ""))
		if def == null or def.planet_bonus.is_empty():
			continue
		if def.is_wonder and not ProductionManager.facility_entry_running(pp, b, def):
			continue
		var n := float(b.get("amount", 1))
		var into: Dictionary = planet
		if not def.planet_wide:
			var c := city_key(pd, b.get("district_id", ""))
			if c == "":
				continue
			if not cities.has(c):
				cities[c] = {}
			into = cities[c]
		for id: String in def.planet_bonus:
			into[id] = float(into.get(id, 0.0)) + float(def.planet_bonus[id]) * n
	if pd != null:
		for p: POIData in pd.custom_pois:
			if not p.is_orbital() or p.constructing:
				continue
			var ddef := DistrictDef.find_by_key(p.type_tag)
			if ddef != null:
				for id: String in ddef.planet_support:
					planet[id] = float(planet.get(id, 0.0)) + float(ddef.planet_support[id])
	var m := {"city": cities, "planet": planet}
	_support_maps[pp.planet_seed] = m
	return m

## 1 + the Capital supports for `id` built in the City `city` (its label).
static func city_support(pp: PlanetProgress, city: String, id: String, pd: PlanetData = null) -> float:
	if city == "":
		return 1.0
	if pd == null:
		pd = GameState.get_planet_data(pp.planet_seed)
	return 1.0 + float(_supports(pp, pd)["city"].get(city, {}).get(id, 0.0))

## 1 + the planet-scale supports for `id`: every finished Orbit district's
## DistrictDef.planet_support (whatever buildings it holds), the world's
## traits (PlanetTags), plus legacy planet_wide buildings.
static func planet_bonus(pp: PlanetProgress, id: String, pd: PlanetData = null) -> float:
	if pd == null:
		pd = GameState.get_planet_data(pp.planet_seed)
	return 1.0 + PlanetTags.planet_fraction(pp.planet_seed, id) \
		+ float(_supports(pp, pd)["planet"].get(id, 0.0))
