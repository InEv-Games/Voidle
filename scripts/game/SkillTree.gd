## SkillTree — Autoload singleton: the research graph, what the player has
## bought, and the modifiers those purchases grant.
##
## Canonical research ids follow docs/design/VOIDLE_GDD.md §17. Older saves use
## the 54 ids of the Act I tree; LEGACY_MAP converts them on load (§17.23) and
## is_unlocked() still answers for them, so old callers keep working.
##
## Rules (§17.3–§17.9):
##   parents      ANY one bought parent opens the node
##   requires     every listed node must be bought as well
##   access       products/minerals the player must be able to get (fuel, rare,
##                goods, moonstone) — an undiscovered mineral is never named
##   events       physical milestones (a Moon production district, …)
##   common       shared progression nodes have their own visual grouping
##   price        base × target level × (1 + surcharge per other bought level)
##   levels       bonuses go to Lv3; effective level = max(bought, inherited)
## Inherited levels come from the fractal buyout (M6); the field is saved now.
##
## TipZeroLayout defines the positions and research adjacency of Type 0.
## Later civilization previews use their own positions and parents.
extends Node

signal skill_unlocked(id: String)

## Free roots. Mining Operations is a paid first research.
const DEFAULT_SKILLS: Array[String] = ["root", "start_energy", "start_science", "start_residential", "start_commercial"]

## Centre node of Civilization 1's tree: stands for the whole Civilization 0 tree.
const LEGACY_NODE_1 := "civilization_0_tree"

## Grid step of the layout (px per unit).
const GRID := 130.0

const TIP_ZERO_LAYOUT = preload("res://scripts/game/TipZeroLayout.gd")
const TIP_ZERO_SAVE_VERSION := 2
const BUILDING_RESEARCH_COSTS := [100.0, 300.0, 900.0, 2700.0]
const LEGACY_RECYCLING_LEVELS := {"recycling_1": 1, "recycling_2": 2}
const RETIRED_RESEARCH: Array[String] = [
	"public_administration", "construction_management", "cluster_planning",
	"independent_centers", "cross_networks", "urban_planning", "fuel_storage",
	"population_reserve", "smart_homes", "materials_science",
]

## A neighbouring research opens an alternate route. Resource and space
## milestones still require their progression in order.
const TIP_ZERO_REQUIRED := {
	"processing_basics": "start_production",
	"fuel_processing": "start_production",
	"dense_fuel": "fuel_processing",
	"volcanic_mining": "fuel_processing",
	"fuel_process_efficiency": "fuel_processing",
	"heat_recovery": "fuel_processing",
	"rare_processing": "fuel_processing",
	"rare_refining": "rare_processing",
	"mantle_cracking": "rare_processing",
	"trade_automation": "trade_access",
	"force_buy": "trade_access",
	"rocketry": "civilization_studies",
	"orbital_assembly": "rocketry",
	"lunar_program": "orbital_assembly",
	"lunar_materials": "lunar_program",
	"advanced_planet_rocket": "lunar_materials",
	"moon_energy": "lunar_materials",
	"moon_production": "lunar_materials",
	"moon_trade": "lunar_materials",
	"moon_population": "lunar_materials",
	"moon_science": "lunar_materials",
	"geography_specialization:terrain_crater": "lunar_program",
	"geography_specialization:terrain_caves": "lunar_program",
	"geography_specialization:terrain_ion_storm": "lunar_program",
}

## The research lines (direction each leaves the centre in; screen space, y down).
const LINE_DIRS := {
	"exploration": Vector2(0, -1),
	"planning":    Vector2(0.70710678, -0.70710678),
	"energy":      Vector2(1, 0),
	"population":  Vector2(0.70710678, 0.70710678),
	"trade":       Vector2(0, 1),
	"science":     Vector2(-0.70710678, 0.70710678),
	"industry":    Vector2(-1, 0),
	"admin":       Vector2(-0.70710678, -0.70710678),
	# columns beside the Exploration line: same direction, own colour
	"orbital":     Vector2(0, -1),
	"lunar":       Vector2(0, -1),
}

## Old Act I id → canonical id(s) (GDD §17.23). Ids missing here were previews
## with no real right; they are dropped from old saves.
const LEGACY_MAP := {
	"root": ["root"],
	"unlock_spaceport": ["rocketry"],
	"unlock_space_station": ["orbital_assembly"],
	"unlock_zero_g_nexus": ["orbital_science"],
	"unlock_orbital_mirrors": ["orbital_mirrors"],
	"unlock_orbital_shipyard": ["orbital_shipyard"],
	"unlock_orbital_offworld_market": ["orbital_offworld_market"],
	"unlock_moon": ["lunar_program"],
	"unlock_solar_panel": ["start_energy"],
	"unlock_wind_turbine": ["wind_power"],
	"solar_efficiency": ["solar_efficiency"],
	"unlock_tidal_generator": ["tidal_power"],
	"power_transmission": ["grid_efficiency"],
	"unlock_geothermal_plant": ["geothermal_power"],
	"unlock_solar_matrix": ["solar_matrix"],
	"unlock_fusion_reactor": ["fusion_power"],
	"unlock_mining": ["start_production", "processing_basics"],
	"unlock_rich_vein_excavator": ["advanced_excavation"],
	"mine_speed": ["extraction_efficiency"],
	"unlock_deep_drill": ["deep_drilling"],
	"deep_mining": ["extraction_efficiency"],
	"unlock_plasma_smelter": ["fuel_processing", "dense_fuel"],
	"unlock_molecular_forge": ["rare_processing"],
	"unlock_mantle_cracker": ["mantle_cracking"],
	"unlock_lab": ["start_science"],
	"science_income_1": ["science_efficiency"],
	"unlock_mountain_observatory": ["mountain_optics"],
	"unlock_advanced_lab": ["advanced_research"],
	"science_income_2": ["science_efficiency"],
	"unlock_particle_accelerator": ["particle_physics"],
	"unlock_residential": ["start_residential"],
	"housing_income_1": ["housing_efficiency"],
	"unlock_seaside_villas": ["coastal_living"],
	"unlock_apartments": ["high_rise"],
	"housing_income_2": ["housing_efficiency"],
	"unlock_luxury_complex": ["luxury_living"],
	"unlock_commercial": ["start_commercial"],
	"unlock_harbor_market": ["harbor_trade"],
	"unlock_bazaar": ["consumer_goods"],
	"trade_income_1": ["trade_efficiency"],
	"unlock_trading_post": ["trade_networks"],
	"trade_income_2": ["trade_efficiency"],
	"unlock_commodities_exchange": ["commodity_markets"],
	"unlock_logistics_center": ["logistics"],
	"unlock_command_center": ["advanced_coordination"],
}

## Pairs of output families that Karma Ağlar (cross_networks) links (§17.21,
## §17.27 "Science–trade, population–science, energy–industry").
const CROSS_FAMILIES := {
	"science": ["commercial", "residential"],
	"commercial": ["science"],
	"residential": ["science"],
	"energy": ["production"],
	"production": ["energy"],
}

# Global set of purchased/unlocked skill IDs
var unlocked_skills: Array[String] = DEFAULT_SKILLS.duplicate()

# Bought levels: { skill_id: int }
var skill_levels: Dictionary = {}

## Levels granted by a later civilization's buyout (M6): { skill_id: int }.
var inherited_levels: Dictionary = {}

enum NodeShape { HEXAGON, DIAMOND, CIRCLE, SQUARE }

# Definitions of all nodes in the skill tree graph
class SkillNode:
	var id: String
	var name: String:
		get: return localized_name()
	var description: String:
		get: return localized_description()
	## Base Science of the first level (GDD "taban Science").
	var cost: float
	var pos: Vector2
	## ANY one of these opens the node.
	var parents: Array[String]
	var tier: int
	var effect_desc: String:
		get:
			var key := feature if not feature.is_empty() else id
			return Narrative.csv_text(Narrative.RESEARCH_CSV, key + ".effect")
	var max_level: int # 1 = single purchase, 3 = levelled bonus
	var shape: NodeShape
	## Main branch for the cross-branch price (energy, production, processing,
	## science, population, trade, public, proximity, distance, geography, common, orbital).
	var branch: String = "common"
	## Buildings this node grants (a building granted by several nodes needs them all).
	var grants: Array[String] = []
	## Every one of these nodes must be bought too.
	var requires: Array[String] = []
	## Products / minerals the player must have access to.
	var access: Array[String] = []
	## Physical milestones (see event_met).
	var events: Array[String] = []
	## Shared Civilization 0 path (no cross-branch price, not counted).
	var common: bool = false
	## Lowest civilization that can buy it.
	var min_civilization: int = 0
	## Civilization this node belongs to (cross-branch counter scope).
	var civilization: int = 0
	## A real right a later buyout may grant (GDD legacy_eligible).
	var legacy_eligible: bool = true
	## Preview only: shown, never purchasable (future content).
	var act2: bool = false
	## Previously bought levels still load and apply, but this node is no longer offered.
	var retired: bool = false
	## Feature id for geography_specialization:<feature> nodes.
	var feature: String = ""
	## The line of the tree it sits on (LINE_DIRS key) — its colour. "bridge"
	## nodes join two lines and draw each link in that line's colour.
	var line: String = "exploration"
	## Small passive bonus per level: { stat: amount } (see _bonus()).
	var bonus: Dictionary = {}

	func localized_name() -> String:
		if not feature.is_empty():
			var terrain := Narrative.csv_text(Narrative.RESEARCH_CSV, feature + ".name", {}, FeatureMap.feature_name(feature))
			return Narrative.ui("research.geography.name", {"terrain": terrain})
		return Narrative.csv_text(Narrative.RESEARCH_CSV, id + ".name", {}, id)

	func localized_description() -> String:
		if not feature.is_empty():
			return Narrative.ui("research.geography.description")
		return Narrative.csv_text(Narrative.RESEARCH_CSV, id + ".description")

	func _init(p_id: String, p_cost: float, p_pos: Vector2, p_parents: Array[String], p_tier: int, p_max_lv: int = 1, p_shape: NodeShape = NodeShape.HEXAGON) -> void:
		id = p_id
		cost = p_cost
		pos = p_pos
		parents = p_parents
		tier = p_tier
		max_level = p_max_lv
		shape = p_shape

# The upgrade graph structure
var nodes: Dictionary = {}
## The Type 0 view draws the same links that determine research adjacency.
var tip_zero_links: Array[Dictionary] = []
## building id -> Array of node ids that grant it (all needed)
var _grant_of: Dictionary = {}
## Bumped on every purchase; caches that depend on research read it.
var version: int = 0

func _init() -> void:
	for s: String in DEFAULT_SKILLS:
		skill_levels[s] = 1
	_add_node("root",
		0.0, Vector2.ZERO, [], 1, 1, NodeShape.CIRCLE)

	# Define the effects and prices first. TipZeroLayout supplies the visible
	# positions, families and neighbours once all the research has been defined.

	# ── Exploration (up): the road to the Moon and the next world ────────────
	# Research prices and prerequisites of the buildings follow the integration
	# decisions of 29.10 (§9–§16): Tier 0 models need no research; Capital
	# supports need none either.
	_line = "exploration"
	_n("civilization_studies",
		50.0, _at("root", -90, 0.85), ["root"], "common",
		{"common": true})
	_n("rocketry",
		900.0, _at("root", -90, 1.7), ["civilization_studies"], "common",
		{"grants": ["spaceport"], "requires": ["fuel_processing"], "common": true})
	_n("orbital_assembly",
		1500.0, _at("rocketry", -90, 3.4), ["rocketry"], "common",
		{"events": ["built:spaceport"], "common": true, "shape": NodeShape.CIRCLE})
	_n("lunar_program",
		1200.0, _at("orbital_assembly", -90, 4.6), ["orbital_assembly"], "common",
		{"events": ["orbit_station"], "common": true, "shape": NodeShape.CIRCLE})
	# 12.11 (K48): the Moon's one task on the road is Moonstone; its own Tier 3
	# buildings make it worth settling
	_n("lunar_materials",
		1200.0, _at("lunar_program", -90, 2.3), ["lunar_program"], "common",
		{"common": true})
	_n("moon_energy",
		BUILDING_RESEARCH_COSTS[3], Vector2.ZERO, [], "energy",
		{"grants": ["helium3_reactor"]})
	_n("moon_production",
		BUILDING_RESEARCH_COSTS[3], Vector2.ZERO, [], "production",
		{"grants": ["cavern_refinery"]})
	_n("moon_trade",
		BUILDING_RESEARCH_COSTS[3], Vector2.ZERO, [], "trade",
		{"grants": ["low_gravity_exchange"]})
	_n("moon_population",
		BUILDING_RESEARCH_COSTS[3], Vector2.ZERO, [], "population",
		{"grants": ["crater_habitat"]})
	_n("moon_science",
		BUILDING_RESEARCH_COSTS[3], Vector2.ZERO, [], "science",
		{"grants": ["ion_research_lab"]})
	_n("advanced_planet_rocket",
		2000.0, _at("lunar_materials", -90, 1.3), ["lunar_materials"], "common",
		{"requires": ["rare_processing"], "events": ["moon_moonstone_100"], "common": true, "shape": NodeShape.CIRCLE})

	# ── Industry (left): Goods → Fuel → Rare on the line, extraction above ──
	_line = "industry"
	# 12.11: the one start node not given at once, so the tutorial's research
	# step took it for free; it costs Science like any research
	_n("start_production",
		BUILDING_RESEARCH_COSTS[0], _at("root", 180, 1.6), ["root"], "production",
		{"common": true})
	_n("processing_basics",
		100.0, _at("start_production", 180, 1.2), ["start_production"], "processing",
		{"grants": ["refinery"], "common": true})
	_n("fuel_processing",
		450.0, _at("processing_basics", 180, 1.2), ["processing_basics"], "processing",
		{"grants": ["compact_fuel_workshop"], "common": true})
	_n("dense_fuel",
		350.0, _at("fuel_processing", 180, 1.15), ["fuel_processing"], "processing",
		{"grants": ["plasma_smelter"]})
	_n("fuel_process_efficiency",
		150.0, _at("dense_fuel", 180, 1.0), ["dense_fuel"], "processing",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("fuel_storage",
		900.0, Vector2(-4.55, -0.75), ["fuel_processing"], "processing")
	_n("rare_processing",
		900.0, _at("fuel_processing", 140, 1.2), ["fuel_processing"], "processing",
		{"grants": ["molecular_forge"], "common": true})
	_n("rare_refining",
		1800.0, _at("rare_processing", 140, 1.15), ["rare_processing"], "processing",
		{"grants": ["rare_element_refinery"]})
	_n("surface_excavation",
		75.0, _at("start_production", -128, 1.25), ["start_production"], "production",
		{"grants": ["mine"]})
	_n("river_extraction",
		75.0, _at("start_production", 140, 1.3), ["start_production"], "production",
		{"grants": ["river_extractor"]})
	_n("deep_drilling",
		350.0, _at("surface_excavation", -160, 1.15), ["surface_excavation"], "production",
		{"grants": ["deep_drill", "storage_facility"]})
	_n("wonder_construction",
		350.0, _at("deep_drilling", -125, 1.2), ["deep_drilling"], "production",
		{"grants": ["wonder_construction_bureau"]})
	_n("geothermal_drilling",
		350.0, Vector2(-3.3, -0.62), ["surface_excavation", "river_extraction"], "production",
		{"grants": ["geothermal_drill"]})
	_n("volcanic_mining",
		350.0, Vector2(-2.75, -1.75), ["surface_excavation", "river_extraction"], "production",
		{"grants": ["volcanic_mine"]})
	_n("mantle_cracking",
		900.0, _at("deep_drilling", -175, 1.15), ["deep_drilling"], "production",
		{"grants": ["mantle_cracker"]})
	_n("extraction_efficiency",
		150.0, _at("deep_drilling", -110, 0.95), ["deep_drilling"], "production",
		{"max": 3, "shape": NodeShape.DIAMOND})

	# ── Energy (right) ───────────────────────────────────────────────────────
	_line = "energy"
	_n("start_energy",
		0.0, _at("root", 0, 1.6), ["root"], "energy",
		{"common": true})
	_n("solar_matrix",
		150.0, _at("start_energy", 0, 1.2), ["start_energy"], "energy",
		{"grants": ["solar_matrix"]})
	_n("fusion_power",
		450.0, _at("solar_matrix", 0, 1.2), ["solar_matrix"], "energy",
		{"grants": ["fission_reactor"], "access": ["fuel"]})
	_n("antimatter_power",
		900.0, _at("fusion_power", 0, 1.2), ["fusion_power"], "energy",
		{"grants": ["antimatter_chamber"], "access": ["rare"], "shape": NodeShape.CIRCLE})
	_n("wind_power",
		150.0, _at("start_energy", -50, 1.2), ["start_energy"], "energy",
		{"grants": ["wind_turbine"]})
	_n("tidal_power",
		150.0, _at("start_energy", 40, 1.25), ["start_energy"], "energy",
		{"grants": ["tidal_generator"]})
	_n("geothermal_power",
		450.0, _at("tidal_power", 0, 1.2), ["tidal_power", "solar_matrix", "wind_power"], "energy",
		{"grants": ["geothermal_plant"]})
	_n("solar_efficiency",
		150.0, _at("solar_matrix", -60, 1.05), ["solar_matrix"], "energy",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("grid_efficiency",
		300.0, _at("solar_efficiency", -30, 1.0), ["solar_efficiency"], "energy",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("emergency_response",
		350.0, _at("solar_matrix", 25, 1.4), ["solar_matrix"], "energy",
		{"grants": ["emergency_response_center"]})

	# ── Population (down-right) ──────────────────────────────────────────────
	_line = "population"
	_n("start_residential",
		0.0, _at("root", 45, 1.6), ["root"], "population",
		{"common": true})
	_n("neighborhood_building",
		75.0, _at("start_residential", 45, 1.2), ["start_residential"], "population",
		{"grants": ["residential"]})
	_n("civil_administration",
		350.0, _at("neighborhood_building", 70, 1.35), ["neighborhood_building"], "population",
		{"grants": ["civil_administration"]})
	_n("high_rise",
		350.0, _at("neighborhood_building", 45, 1.2), ["neighborhood_building", "coastal_living", "forest_living"], "population",
		{"grants": ["apartments"]})
	_n("luxury_living",
		900.0, _at("high_rise", 45, 1.2), ["high_rise"], "population",
		{"grants": ["luxury_complex"], "access": ["rare"]})
	_n("housing_efficiency",
		150.0, _at("luxury_living", 45, 1.0), ["luxury_living"], "population",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("coastal_living",
		75.0, _at("start_residential", 20, 1.9), ["start_residential"], "population",
		{"grants": ["mountain_terraces"]})
	_n("forest_living",
		75.0, _at("start_residential", 62, 1.55), ["start_residential"], "population",
		{"grants": ["forest_homes"]})
	_n("desert_living",
		350.0, _at("high_rise", -25, 2.3), ["neighborhood_building", "coastal_living", "forest_living"], "population",
		{"grants": ["desert_habitat"]})
	_n("civic_enterprise",
		150.0, _at("neighborhood_building", 80, 1.15), ["neighborhood_building"], "population",
		{})
	_n("free_research",
		150.0, _at("civic_enterprise", 60, 1.1), ["civic_enterprise"], "population",
		{})
	_n("population_reserve",
		300.0, _at("free_research", 60, 1.05), ["free_research"], "population",
		{})

	# ── Trade (down) ─────────────────────────────────────────────────────────
	_line = "trade"
	_n("start_commercial",
		0.0, _at("root", 90, 1.6), ["root"], "trade",
		{"common": true})
	_n("trade_access",
		150.0, _at("start_commercial", 90, 1.2), ["start_commercial"], "trade",
		{"common": true})
	_n("local_business",
		150.0, _at("start_commercial", 55, 1.35), ["start_commercial"], "trade",
		{"grants": ["local_trade_center"]})
	_n("lakeside_trade",
		150.0, _at("start_commercial", 120, 1.35), ["start_commercial"], "trade",
		{"grants": ["lakeside_market"]})
	_n("glacier_trade",
		150.0, _at("start_commercial", 105, 2.3), ["start_commercial"], "trade",
		{"grants": ["glacier_exchange"]})
	_n("trade_networks",
		350.0, _at("local_business", 75, 1.45), ["local_business", "lakeside_trade", "glacier_trade"], "trade",
		{"grants": ["trading_post"]})
	_n("commodity_markets",
		900.0, _at("trade_networks", 90, 1.2), ["trade_networks"], "trade",
		{"grants": ["commodities_exchange"], "access": ["rare"], "shape": NodeShape.CIRCLE})
	_n("trade_automation",
		300.0, _at("trade_access", 90, 1.0), ["trade_access"], "trade",
		{"grants": ["trade_administration"]})
	_n("force_buy",
		300.0, _at("trade_automation", 90, 1.0), ["trade_automation"], "trade",
		{})
	_n("harbor_trade",
		350.0, _at("trade_networks", 40, 1.35), ["local_business", "lakeside_trade", "glacier_trade"], "trade",
		{"grants": ["volcanic_market"]})
	_n("trade_efficiency",
		150.0, _at("trade_networks", -130, 0.9), ["trade_networks"], "trade",
		{"max": 3, "shape": NodeShape.DIAMOND})

	# ── Science (down-left) ──────────────────────────────────────────────────
	_line = "science"
	_n("start_science",
		0.0, _at("root", 135, 1.6), ["root"], "science",
		{"common": true})
	_n("field_research",
		100.0, _at("start_science", 135, 1.2), ["start_science"], "science",
		{"grants": ["lab"]})
	_n("science_efficiency",
		150.0, _at("field_research", 105, 1.05), ["field_research"], "science",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("advanced_research",
		350.0, _at("field_research", 135, 1.2), ["field_research", "mountain_optics", "forest_research"], "science",
		{"grants": ["advanced_lab"]})
	_n("particle_physics",
		900.0, _at("advanced_research", 135, 1.2), ["advanced_research"], "science",
		{"grants": ["particle_accelerator"], "access": ["rare"], "shape": NodeShape.CIRCLE})
	_n("mountain_optics",
		100.0, _at("start_science", 165, 1.6), ["start_science"], "science",
		{"grants": ["mountain_observatory"]})
	_n("forest_research",
		100.0, _at("start_science", 100, 1.35), ["start_science"], "science",
		{"grants": ["forest_research_station"]})
	_n("desert_research",
		350.0, _at("advanced_research", 180, 1.2), ["field_research", "mountain_optics", "forest_research"], "science",
		{"grants": ["desert_research_station"]})

	# ── Administration (up-left) ─────────────────────────────────────────────
	# The five Capital supports need no research (§9.1): they are open from the start.
	_line = "admin"
	_n("public_administration",
		350.0, _at("root", -135, 1.6), ["root"], "public",
		{})
	_n("settlement_layout",
		250.0, _at("public_administration", -135, 1.2), ["public_administration"], "public",
		{})
	_n("construction_management",
		350.0, _at("settlement_layout", -135, 1.15), ["settlement_layout"], "public",
		{})
	_n("recycling",
		250.0, _at("public_administration", -100, 1.15), ["public_administration"], "public",
		{"max": 2, "shape": NodeShape.DIAMOND})

	# ── Planning (up-right): proximity, distance and terrain ──────────────────
	_line = "planning"
	_n("cluster_planning",
		200.0, _at("root", -45, 1.6), ["root"], "proximity",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("independent_centers",
		200.0, _at("cluster_planning", -45, 1.05), ["cluster_planning"], "distance",
		{"max": 3, "shape": NodeShape.DIAMOND})
	_n("cross_networks",
		450.0, _at("independent_centers", 0, 1.15), ["independent_centers"], "proximity", {})

	# ── Small passives, terrain specialisations and bridges ──────────────────
	# Small diamonds hang off the node they relate to (PoE-style minors).
	_minor("bulk_haulage", 100.0, "mantle_cracking", 180, 1.0,
		"production", {"mine_output": 0.05})
	_minor("heat_recovery", 150.0, "dense_fuel", -90, 0.9,
		"processing", {"fuel": 0.05})
	_minor("load_balancing", 100.0, "wind_power", 160, 0.9,
		"energy", {"energy_consume": -0.03})
	_minor("peer_review", 150.0, "advanced_research", 70, 1.1,
		"science", {"science": 0.05})
	_minor("market_stalls", 100.0, "local_business", 40, 1.0,
		"trade", {"credits": 0.05})
	_minor("zoning", 150.0, "high_rise", 70, 0.9,
		"population", {"housing": 0.05})
	_minor("district_charter", 500.0, "construction_management", -130, 1.0,
		"public", {"max_districts": 1.0})
	_minor("urban_planning", 150.0, "cross_networks", -130, 1.0,
		"proximity", {"proximity": 0.05})

	# Each terrain feature with a production bonus gets three research levels.
	for fid: String in FeatureMap.CATALOGUE:
		var host: Array = GEO_HOSTS.get(fid, ["root", 0.0, 1.0])
		var gid := "geography_specialization:" + fid
		_line = (nodes[host[0]] as SkillNode).line
		_n(gid,
			200.0, _at(host[0], host[1], host[2]), [host[0]], "geography",
			{"max": 3, "shape": NodeShape.DIAMOND})
		(nodes[gid] as SkillNode).feature = fid

	# Bridges: one per pair of neighbouring lines, all on one outer ring
	# (BRIDGE_RING) on the bisector between the two lines; either side opens
	# them, and the links are drawn as arcs along the ring.
	_bridge("materials_science", 250.0,
		"rare_processing", "mountain_optics", 157.5, "science",
		{"bonus": {"mine_output": 0.03, "science": 0.03}})
	_bridge("smart_homes", 250.0,
		"fusion_power", "cross_networks", -22.5, "proximity",
		{"bonus": {"proximity": 0.03, "energy_consume": -0.02}})

	_line = "exploration"

	# ── Later civilizations ──────────────────────────────────────────────────
	# Civilization 0's tree shows the next tree's door at its top; double-click
	# opens it. Every later tree has the previous tree as its centre node
	# (KARARLAR §8): double-click goes down into it, and buying it is the buyout.
	_n("civilization_1_root",
		0.0, _at("advanced_planet_rocket", -90, 1.5), ["advanced_planet_rocket"], "common",
		{"act2": true, "min_civ": 1, "legacy": false, "shape": NodeShape.CIRCLE})
	_n(LEGACY_NODE_1,
		0.0, Vector2.ZERO, [], "common",
		{"min_civ": 1, "civ": 1, "legacy": false, "common": true, "shape": NodeShape.CIRCLE})
	var fams := [["energy", "Energy", Vector2(2, 0)], ["production", "Production", Vector2(-2, 0)],
		["science", "Science", Vector2(-1.4, 1.8)], ["residential", "Residential", Vector2(1.4, 1.8)],
		["commercial", "Commercial", Vector2(0, -2)]]
	var fam_line := {"energy": "energy", "production": "industry", "science": "science",
		"residential": "population", "commercial": "trade"}
	for f: Array in fams:
		_line = fam_line[f[0]]
		_n("research_t1_subtype_" + String(f[0]),
			500.0, f[2], [LEGACY_NODE_1], String(f[0]),
			{"max": 3, "min_civ": 1, "civ": 1, "shape": NodeShape.HEXAGON})
	_line = "exploration"
	_n("orbital_storage",
		600.0, Vector2(0, -3.2), ["research_t1_subtype_commercial"], "orbital",
		{"act2": true, "min_civ": 1, "civ": 1, "legacy": false})
	_apply_tip_zero_layout()

func _apply_tip_zero_layout() -> void:
	for id: String in RETIRED_RESEARCH:
		(nodes[id] as SkillNode).retired = true
	var rim_angles := {}
	for line: String in TIP_ZERO_LAYOUT.NODES:
		var section: Dictionary = TIP_ZERO_LAYOUT.NODES[line]
		for id: String in section:
			var node: SkillNode = nodes[id]
			var entry: Array = section[id]
			var point: Variant = entry[0]
			if point is Vector2:
				node.pos = TIP_ZERO_LAYOUT.position(point)
			else:
				rim_angles[id] = float(point)
				node.pos = TIP_ZERO_LAYOUT.rim_position(float(point))
			node.line = line
			node.parents.clear()
			var marker := String(entry[1]) if entry.size() > 1 else ""
			match marker:
				"core", "major": node.shape = NodeShape.CIRCLE
				"building", "moon": node.shape = NodeShape.SQUARE
				"specialisation": node.shape = NodeShape.DIAMOND
	for id: String in TIP_ZERO_REQUIRED:
		(nodes[id] as SkillNode).requires.append(TIP_ZERO_REQUIRED[id])

	for index in range(TIP_ZERO_LAYOUT.RIM.size()):
		var a: String = TIP_ZERO_LAYOUT.RIM[index]
		var b: String = TIP_ZERO_LAYOUT.RIM[(index + 1) % TIP_ZERO_LAYOUT.RIM.size()]
		_add_tip_zero_link(a, b, "bridge", "rim", TIP_ZERO_LAYOUT.rim_segment(rim_angles[a], rim_angles[b]))
	for edge: Array in TIP_ZERO_LAYOUT.LINKS:
		var a: String = edge[0]
		var b: String = edge[1]
		var points := PackedVector2Array([(nodes[a] as SkillNode).pos])
		if edge.size() > 4:
			for bend: Vector2 in edge[4]:
				points.append(TIP_ZERO_LAYOUT.position(bend))
		points.append((nodes[b] as SkillNode).pos)
		_add_tip_zero_link(a, b, edge[2], edge[3], points)

func _add_tip_zero_link(a: String, b: String, line: String, style: String, points: PackedVector2Array) -> void:
	var first: SkillNode = nodes[a]
	var second: SkillNode = nodes[b]
	if a != "root" and not second.act2:
		first.parents.append(b)
	if b != "root" and not first.act2:
		second.parents.append(a)
	tip_zero_links.append({"a": a, "b": b, "line": line, "style": style, "points": points})

## Line the next _n() calls go on (set before each family in _init).
var _line := "exploration"

## Where each terrain specialisation hangs: [host node, angle°, step].
const GEO_HOSTS := {
	"terrain_plain":      ["geothermal_drilling", 60.0, 0.9],
	"terrain_desert":     ["desert_research", 120.0, 1.0],
	"terrain_geothermal": ["forest_research", 70.0, 0.9],
	"terrain_volcanic":   ["volcanic_mining", -80.0, 1.0],
	"terrain_mountain":   ["coastal_living", -55.0, 1.0],
	"terrain_ruins":      ["trade_networks", 170.0, 1.0],
	"terrain_seacoast":   ["tidal_power", -30.0, 1.0],
	"terrain_lakeside":   ["lakeside_trade", 160.0, 1.0],
	"terrain_river":      ["river_extraction", -160.0, 1.0],
	"terrain_forest":     ["forest_living", 120.0, 0.9],
	"terrain_tundra":     ["particle_physics", 90.0, 1.1],
	"terrain_crater":     ["lunar_program", -25.0, 1.0],
	"terrain_caves":      ["lunar_program", -155.0, 1.0],
	"terrain_ion_storm":  ["lunar_program", 35.0, 1.0],
}

## A small passive (one level) hanging off `host` on its line.
func _minor(id: String, cost: float, host: String, deg: float, step: float,
		branch: String, bonus: Dictionary) -> void:
	_line = (nodes[host] as SkillNode).line
	_n(id, cost, _at(host, deg, step), [host], branch, {"shape": NodeShape.DIAMOND, "bonus": bonus})

## Radius (grid units) of the outer ring the bridges sit on.
const BRIDGE_RING := 5.4

## A node between two neighbouring lines, opened from either: on the bridge
## ring at screen angle `deg` (the bisector of the two lines).
func _bridge(id: String, cost: float, a: String, b: String, deg: float,
		branch: String, opts: Dictionary) -> void:
	_line = "bridge"
	_n(id, cost, Vector2.from_angle(deg_to_rad(deg)) * BRIDGE_RING, [a, b], branch, opts)

## Grid position `step` units from node `from`, at screen angle `deg`
## (0 = right, -90 = up). Lines fork by giving siblings different angles.
func _at(from: String, deg: float, step: float) -> Vector2:
	var base: Vector2 = Vector2.ZERO if from == "root" else (nodes[from] as SkillNode).pos / GRID
	return base + Vector2.from_angle(deg_to_rad(deg)) * step

## Shorthand: opts = {max, shape, grants, requires, access, events, common,
## min_civ, civ, legacy, act2}. `pos` is in grid units.
func _n(id: String, cost: float, pos: Vector2, parents: Array[String],
		branch: String, opts: Dictionary = {}) -> void:
	var default_shape := NodeShape.HEXAGON
	_add_node(id, cost, pos * GRID, parents, 1, int(opts.get("max", 1)), opts.get("shape", default_shape))
	var node: SkillNode = nodes[id]
	node.branch = branch
	node.line = _line
	node.bonus = opts.get("bonus", {})
	node.act2 = opts.get("act2", false)
	node.common = opts.get("common", false)
	node.min_civilization = int(opts.get("min_civ", 0))
	node.civilization = int(opts.get("civ", 0))
	node.legacy_eligible = opts.get("legacy", true)
	for s: String in opts.get("requires", []):
		node.requires.append(s)
	for s: String in opts.get("access", []):
		node.access.append(s)
	for s: String in opts.get("events", []):
		node.events.append(s)
	for b: String in opts.get("grants", []):
		node.grants.append(b)
		if not _grant_of.has(b):
			_grant_of[b] = []
		(_grant_of[b] as Array).append(id)

func _add_node(id: String, cost: float, pos: Vector2, parents: Array[String], tier: int, max_lv: int = 1, shape: NodeShape = NodeShape.HEXAGON) -> void:
	nodes[id] = SkillNode.new(id, cost, pos, parents, tier, max_lv, shape)

func _ready() -> void:
	# Research prices follow the building's production tier, including site-specific
	# variants with cheaper construction. Multi-building research uses the highest tier.
	for node: SkillNode in nodes.values():
		if node.civilization != 0 or node.retired or node.grants.is_empty():
			continue
		var building_tier := -1
		for id: String in node.grants:
			var building := BuildingDef.find(id)
			if building != null and not building.retired:
				building_tier = maxi(building_tier, building.tier)
		if building_tier >= 0 and building_tier < BUILDING_RESEARCH_COSTS.size():
			node.cost = BUILDING_RESEARCH_COSTS[building_tier]

func _also_grant(building_id: String, ids: Array[String]) -> void:
	_grant_of[building_id] = ids.duplicate()

# ── Requirements ─────────────────────────────────────────────────────────────

## Why the extra conditions of `id` aren't met yet ("" when they are): the
## required nodes, product / mineral access and physical events. Parents are
## checked separately (parent_ok). An undiscovered mineral is never named.
func gate_block(id: String) -> String:
	var node: SkillNode = nodes.get(id, null)
	if node == null:
		return ""
	var missing: Array[String] = []
	if node.min_civilization > GameState.playable_content_type:
		missing.append("Civilization Type %d content (not playable in the demo)" % node.min_civilization)
	for s: String in node.requires:
		if not is_unlocked(s):
			var other: SkillNode = nodes.get(s, null)
			missing.append(other.name if other else s)
	for a: String in node.access:
		if not has_access(a):
			missing.append(access_label(a))
	for e: String in node.events:
		if not event_met(e):
			missing.append(event_label(e))
	return "" if missing.is_empty() else "Requires " + ", ".join(missing)

## True when the player can obtain this product / mineral.
func has_access(key: String) -> bool:
	match key:
		"goods": return is_unlocked("processing_basics")
		"fuel":  return is_unlocked("fuel_processing")
		"rare":  return is_unlocked("rare_processing")
		"moonstone": return Economy.is_mineral_discovered("moonstone")
	return false

func access_label(key: String) -> String:
	match key:
		"goods": return "Goods access (Basic Processing)"
		"fuel":  return "Fuel access (Fuel Processing)"
		"rare":  return "Rare access (Rare Processing)"
		"moonstone": return "Moonstone access" if Economy.is_mineral_discovered("moonstone") else "access to an undiscovered mineral"
	return key

## Physical milestones:
##   moon_production     a finished Production district on the Moon
##   moon_city           a finished City on the Moon
##   moon_moonstone_100  100 Moonstone mined on the Moon (GameState.moon_local_moonstone)
##   built:<building>    a finished building of that id anywhere
func event_met(key: String) -> bool:
	if key.begins_with("built:"):
		return _has_built(key.trim_prefix("built:"))
	match key:
		"moon_production": return _moon_has(POIData.POIType.MINING)
		"moon_city":       return _moon_has(POIData.POIType.CITY)
		"orbit_station":   return _home_station_built()
		"moon_moonstone_100": return GameState.moon_local_moonstone >= 100.0
	return false

func event_label(key: String) -> String:
	if key.begins_with("built:"):
		var def := BuildingDef.find(key.trim_prefix("built:"))
		return "a built %s" % (def.display_name if def else key.trim_prefix("built:"))
	match key:
		"moon_production": return "a finished Production district on the Moon"
		"orbit_station":   return "your home world's Orbit (its Orbit City built)"
		"moon_city":       return "a City on the Moon"
		"moon_moonstone_100":
			var mined := "%.0f" % minf(GameState.moon_local_moonstone, 100.0)
			var what := "Moonstone" if Economy.is_mineral_discovered("moonstone") else "local mineral"
			return "100 %s mined on the Moon (%s/100)" % [what, mined]
	return key

func _moon_has(poi_type: POIData.POIType) -> bool:
	for pp: PlanetProgress in GameState._planet_progress.values():
		var pd: PlanetData = GameState.get_planet_data(pp.planet_seed)
		if pd == null or pd.planet_type != PlanetData.Type.MOON:
			continue
		for p: POIData in pd.custom_pois:
			if p.poi_type == poi_type and not p.constructing and not p.is_orbital():
				return true
	return false

## A finished station in the home world's orbit.
func _home_station_built() -> bool:
	var pd: PlanetData = GameState.get_planet_data(GameState.home_planet_seed)
	if pd == null:
		return false
	for p: POIData in pd.custom_pois:
		if p.is_orbital() and not p.constructing:
			return true
	return false

func _has_built(building_id: String) -> bool:
	for pp: PlanetProgress in GameState._planet_progress.values():
		for b: Dictionary in pp.buildings:
			if b.get("building_id", "") == building_id and not b.get("constructing", false):
				return true
	return false

## True when at least one parent is bought (or the node has none).
func parent_ok(id: String) -> bool:
	var node: SkillNode = nodes.get(id, null)
	if node == null:
		return false
	# Older course layouts can require Solar Matrix when their site cannot take a turbine.
	if id == "solar_matrix" and ColonyTutorial.active() and ColonyTutorial.permits_research(id):
		return is_unlocked("start_energy")
	if node.parents.is_empty():
		return true
	for p: String in node.parents:
		if is_unlocked(p):
			return true
	return false

# ── Buildings ────────────────────────────────────────────────────────────────

## True when every node that grants this building is bought.
func building_unlocked(building_id: String) -> bool:
	if building_id == "storage_facility" and is_unlocked("fuel_storage"):
		return true   # Bulk Storage was a paid unlock in older saves.
	var ids: Array = _grant_of.get(building_id, [])
	if ids.is_empty():
		return false
	for id: String in ids:
		if not is_unlocked(id):
			return false
	return true

## The (first) node that grants a building ("" when none does).
func node_for_building(building_id: String) -> String:
	var ids: Array = _grant_of.get(building_id, [])
	return String(ids[0]) if not ids.is_empty() else ""

## Every node a building needs.
func nodes_for_building(building_id: String) -> Array:
	return _grant_of.get(building_id, [])

# ── State ────────────────────────────────────────────────────────────────────

## Canonical id for an id that may come from the old tree.
func canonical(id: String) -> String:
	if LEGACY_RECYCLING_LEVELS.has(id):
		return "recycling"
	if nodes.has(id):
		return id
	var mapped: Array = LEGACY_MAP.get(id, [])
	return String(mapped[0]) if not mapped.is_empty() else id

func is_unlocked(id: String) -> bool:
	if id == "root":
		return true
	if LEGACY_RECYCLING_LEVELS.has(id):
		return get_skill_level("recycling") >= int(LEGACY_RECYCLING_LEVELS[id])
	if not nodes.has(id) and LEGACY_MAP.has(id):
		for c: String in LEGACY_MAP[id]:
			if not is_unlocked(c):
				return false
		return true
	return id in unlocked_skills or int(inherited_levels.get(id, 0)) > 0

## Effective level: the higher of the bought and the inherited level.
func get_skill_level(id: String) -> int:
	if id == "root":
		return 1
	if LEGACY_RECYCLING_LEVELS.has(id):
		return int(is_unlocked(id))
	id = canonical(id)
	var own := int(skill_levels.get(id, 1)) if id in unlocked_skills else 0
	return maxi(own, int(inherited_levels.get(id, 0)))

## Bought levels raise the price of other research. A free start or an
## inherited level does not contribute a surcharge.
func cross_branch_count(id: String) -> int:
	var n := 0
	for s: String in unlocked_skills:
		var other: SkillNode = nodes.get(s, null)
		if other != null and not other.retired and s != id and other.cost > 0.0 and not SessionPrep.BOON_SKILLS.get(GameState.start_boon, []).has(s):
			n += int(skill_levels.get(s, 1))
	return n

## Research surcharge shared by every branch.
func cross_branch_mult(id: String) -> float:
	return 1.0 + Balance.cfg.research_cross_branch * float(cross_branch_count(id))

## Price of the next level: base × target level × cross-branch factor.
func get_next_cost(id: String) -> float:
	if id == LEGACY_NODE_1:
		return buyout_cost(0)
	var node: SkillNode = nodes.get(id, null)
	if node == null or node.retired:
		return 0.0
	var cur_lv := get_skill_level(id)
	if cur_lv >= node.max_level:
		return 0.0
	return node.cost * float(cur_lv + 1) * cross_branch_mult(id)

## Science still needed to bring a node to its max level at today's prices.
func missing_cost(id: String) -> float:
	var node: SkillNode = nodes.get(id, null)
	if node == null or node.retired or node.act2:
		return 0.0
	var total := 0.0
	for lv in range(get_skill_level(id) + 1, node.max_level + 1):
		total += node.cost * float(lv) * cross_branch_mult(id)
	return total

# ── Fractal buyout (KARARLAR §8) ─────────────────────────────────────────────

## Real rights of a civilization's tree a buyout covers (no previews, no roots
## of later trees, no rights marked non-inheritable).
func buyout_nodes(civ: int) -> Array[String]:
	var out: Array[String] = []
	for id: String in nodes:
		var n: SkillNode = nodes[id]
		if n.civilization == civ and n.legacy_eligible and not n.retired and not n.act2 and id != "root" and id != LEGACY_NODE_1:
			out.append(id)
	return out

## Buyout price: exactly the sum of every missing node and level of that tree
## at today's prices (bought levels are left out; no discount, no fixed price).
func buyout_cost(civ: int) -> float:
	var total := 0.0
	for id: String in buyout_nodes(civ):
		total += missing_cost(id)
	return total

## Missing nodes and levels the buyout would grant.
func buyout_missing(civ: int) -> int:
	var n := 0
	for id: String in buyout_nodes(civ):
		n += maxi((nodes[id] as SkillNode).max_level - get_skill_level(id), 0)
	return n

func buyout_block(civ: int) -> String:
	if GameState.playable_content_type < civ + 1:
		return "Preview only: Civilization Type %d isn't playable in the demo" % (civ + 1)
	if buyout_missing(civ) == 0:
		return "Nothing missing"
	if GameState.science_points < buyout_cost(civ):
		return "Not enough Science"
	return ""

## Buys every missing level of that tree as inherited levels. Grants research
## rights only: no buildings, districts, discoveries or free updates.
func buyout(civ: int) -> bool:
	if buyout_block(civ) != "":
		return false
	if not GameState.spend_science(buyout_cost(civ)):
		return false
	for id: String in buyout_nodes(civ):
		var had := is_unlocked(id)
		inherited_levels[id] = (nodes[id] as SkillNode).max_level
		if not had:
			_on_first_level(id)
	version += 1
	skill_unlocked.emit(LEGACY_NODE_1)
	GameState.save()
	return true

## Why `id` can't be bought right now ("" when it can).
func purchase_block(id: String) -> String:
	if not ColonyTutorial.permits_research(id):
		return "Follow the advisor's current research"
	var node: SkillNode = nodes.get(id, null)
	if node == null:
		return "Unknown research"
	if node.retired or node.act2:
		return "Not available yet"
	if id == LEGACY_NODE_1:
		return buyout_block(0)
	var cur_lv := get_skill_level(id)
	if cur_lv >= node.max_level:
		return "Fully researched"
	if cur_lv == 0:
		if not parent_ok(id):
			return "Research a connected node first"
		var g := gate_block(id)
		if g != "":
			return g
	if GameState.science_points < get_next_cost(id):
		return "Not enough Science"
	return ""

## The purchase as a command (can_execute = purchase_block, execute = purchase_skill).
func research_command(id: String) -> GameCommand:
	var node: SkillNode = nodes.get(id, null)
	return GameCommand.make("research:" + id, node.name if node else id,
		func() -> void: purchase_skill(id), purchase_block.bind(id),
		{"cost": "%s Science" % Economy.fmt(get_next_cost(id))})

# Check if a skill can be purchased / upgraded
func can_purchase(id: String) -> bool:
	return purchase_block(id) == ""

# Buy or upgrade a skill node
func purchase_skill(id: String) -> bool:
	if not ColonyTutorial.permits_research(id):
		return false
	if id == LEGACY_NODE_1:
		return buyout(0)
	if not can_purchase(id):
		return false
	if not GameState.spend_science(get_next_cost(id)):
		return false
	var cur_lv := get_skill_level(id)
	if not id in unlocked_skills:
		unlocked_skills.append(id)
	skill_levels[id] = cur_lv + 1
	if cur_lv == 0:
		_on_first_level(id)
	version += 1
	skill_unlocked.emit(id)
	GameState.save()
	return true

## Side effects of a node's first level.
func _on_first_level(id: String) -> void:
	var node: SkillNode = nodes[id]
	for bid: String in node.grants:
		if building_unlocked(bid):
			GameState.unlock_building(bid)
	if id == "lunar_program":   # opens the Local System view and the Moon
		GameState.moon_unlocked = true
		GameState.unlock_changed.emit("moon_unlocked", true)

## Grants a node without paying (dev console, migration).
func grant(id: String, level: int = 1) -> void:
	var node: SkillNode = nodes.get(id, null)
	if node == null or node.retired:
		return
	if not id in unlocked_skills:
		unlocked_skills.append(id)
		_on_first_level(id)
	skill_levels[id] = clampi(maxi(level, int(skill_levels.get(id, 0))), 1, node.max_level)
	version += 1
	skill_unlocked.emit(id)

func is_visible(id: String) -> bool:
	var node: SkillNode = nodes.get(id, null)
	if node == null or node.retired:
		return false
	if node.civilization > 0 or bool(get_meta("debug_reveal_all", true)):
		return true
	# The developer console can still narrow the view to reachable research.
	return is_unlocked(id) or parent_ok(id)

## Effect line for the tooltip (numbers from the balance profile where they live there).
func effect_text(id: String) -> String:
	var node: SkillNode = nodes.get(id, null)
	if node == null:
		return ""
	match id:
		"civic_enterprise":
			return "+%s %s / month per 1,000 idle population" % [Economy.fmt(Balance.cfg.idle_pop_credits_per_1000 * GameState.MONTH_SEC / 60.0), UIIcons.bb("credits")]
		"free_research":
			return "+%s %s / month per 1,000 idle population" % [Economy.fmt(Balance.cfg.idle_pop_science_per_1000 * GameState.MONTH_SEC / 60.0), UIIcons.bb("science")]
	return node.effect_desc

# ── Save / load ──────────────────────────────────────────────────────────────

func reset_to_defaults() -> void:
	unlocked_skills.clear()
	skill_levels.clear()
	inherited_levels.clear()
	for s: String in DEFAULT_SKILLS:
		unlocked_skills.append(s)
		skill_levels[s] = 1
	version += 1

func get_save_data() -> Dictionary:
	return {"unlocked_skills": unlocked_skills.duplicate(), "skill_levels": skill_levels.duplicate(),
		"inherited_levels": inherited_levels.duplicate(), "tip_zero_version": TIP_ZERO_SAVE_VERSION}

## Loads bought research; old Act I ids are converted (GDD §17.23–§17.24):
## merged bonus pairs keep the higher old level, capped at the new max.
func load_save_data(data: Dictionary) -> void:
	reset_to_defaults()
	var old_levels: Dictionary = data.get("skill_levels", {})
	for raw in data.get("unlocked_skills", []):
		var sid := String(raw)
		var targets: Array = [sid] if nodes.has(sid) else LEGACY_MAP.get(sid, [])
		if LEGACY_RECYCLING_LEVELS.has(sid):
			targets = ["recycling"]
		for t: String in targets:
			var node: SkillNode = nodes.get(t, null)
			if node == null or node.act2:
				continue
			var old_level := maxi(int(old_levels.get(sid, 1)), int(LEGACY_RECYCLING_LEVELS.get(sid, 0)))
			var lv := clampi(old_level, 1, node.max_level)
			if not t in unlocked_skills:
				unlocked_skills.append(t)
			skill_levels[t] = maxi(lv, int(skill_levels.get(t, 0)))
	var inh: Dictionary = data.get("inherited_levels", {})
	for k in inh:
		var sid := String(k)
		var lv := int(inh[k])
		if lv <= 0:
			continue
		var target := sid
		if LEGACY_RECYCLING_LEVELS.has(sid):
			target = "recycling"
			lv = maxi(lv, int(LEGACY_RECYCLING_LEVELS[sid]))
		var node: SkillNode = nodes.get(target, null)
		if node != null:
			inherited_levels[target] = maxi(int(inherited_levels.get(target, 0)), mini(lv, node.max_level))
	if int(data.get("tip_zero_version", 1)) < TIP_ZERO_SAVE_VERSION:
		# Old Lunar Materials and fuel research already gave these rights.
		if is_unlocked("lunar_materials"):
			inherited_levels["moon_energy"] = 1
			inherited_levels["moon_trade"] = 1
		if not is_unlocked("fuel_processing") and (is_unlocked("volcanic_mining") or is_unlocked("dense_fuel")):
			inherited_levels["fuel_processing"] = 1
	version += 1

# ── Dynamic Modifiers read by GameState/ProductionManager ─────────────────────

func _lv(id: String) -> int:
	return get_skill_level(id)

## Sum of the small-passive bonuses for `stat` (node.bonus × level), cached
## per research version.
var _bonus_cache: Dictionary = {}
var _bonus_ver := -1
func _bonus(stat: String) -> float:
	if _bonus_ver != version:
		_bonus_cache.clear()
		_bonus_ver = version
	if _bonus_cache.has(stat):
		return _bonus_cache[stat]
	var total := 0.0
	for id: String in nodes:
		var n: SkillNode = nodes[id]
		if n.bonus.has(stat):
			total += float(n.bonus[stat]) * float(get_skill_level(id))
	_bonus_cache[stat] = total
	return total

func get_solar_mult() -> float:
	return 1.0 + 0.10 * _lv("solar_efficiency") + _bonus("solar")

## Mines no longer speed up (Extraction Efficiency raises output instead).
func get_mine_speed_mult() -> float:
	return 1.0

func get_mine_output_mult() -> float:
	return 1.0 + 0.10 * _lv("extraction_efficiency") + _bonus("mine_output")

func get_fuel_mult() -> float:
	return 1.0 + 0.10 * _lv("fuel_process_efficiency") + _bonus("fuel")

func get_credits_mult() -> float:
	return 1.0 + 0.10 * _lv("trade_efficiency") + _bonus("credits")

func get_science_mult() -> float:
	return 1.0 + 0.10 * _lv("science_efficiency") + _bonus("science")

## Housing from buildings (population capacity).
func get_housing_mult() -> float:
	return 1.0 + 0.10 * _lv("housing_efficiency") + _bonus("housing")

func get_energy_consume_mult() -> float:
	return maxf(0.1, 1.0 - 0.05 * _lv("grid_efficiency") + _bonus("energy_consume"))

## Cluster Planning: every same-family proximity contribution ×(1 + 0.1//level).
func get_proximity_mult() -> float:
	return 1.0 + 0.10 * _lv("cluster_planning") + _bonus("proximity")

## Independent Centres: points added to a distance bonus that is already > 0.
func get_distance_bonus_add() -> float:
	return 0.10 * _lv("independent_centers")

## Geography specialisation: the feature's bonus ×(1 + 0.1//level).
func get_feature_mult(feature_id: String) -> float:
	return 1.0 + 0.10 * _lv("geography_specialization:" + feature_id)

## Mixed Networks: families that support `family` across the family line.
func cross_families(family: String) -> Array:
	if not is_unlocked("cross_networks"):
		return []
	return CROSS_FAMILIES.get(family, [])

## Idle-population income per minute per 1,000 idle (0 until researched).
func idle_credits_per_1000() -> float:
	return Balance.cfg.idle_pop_credits_per_1000 if is_unlocked("civic_enterprise") else 0.0

func idle_science_per_1000() -> float:
	return Balance.cfg.idle_pop_science_per_1000 if is_unlocked("free_research") else 0.0

## Production Reserve: +2% per full 10% of idle population, at most +20%.
func reserve_mult(idle_ratio: float) -> float:
	if not is_unlocked("population_reserve"):
		return 1.0
	return 1.0 + minf(0.02 * floorf(clampf(idle_ratio, 0.0, 1.0) * 10.0), 0.20)

func get_global_speed_mult() -> float:
	return 1.0

func get_generator_output_mult() -> float:
	return 1.0

func get_refinery_speed_mult() -> float:
	return 1.0

func get_mining_energy_mult() -> float:
	return 1.0

func get_max_districts_add() -> int:
	return int(_bonus("max_districts"))

func get_trade_output_mult() -> float:
	return 1.0

func get_trade_speed_mult() -> float:
	return 1.0

func get_trade_maintenance_mult() -> float:
	return 1.0
