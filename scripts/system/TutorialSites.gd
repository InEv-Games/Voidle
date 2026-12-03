class_name TutorialSites
extends RefCounted

const PLAN := "course:sites"
const FIXED_COURSE := "course:fixed_corara"
const FIXED_WORLD_GEN := 2
# Five homes cover the Market's workforce. Four arrays cover the Quarry and Warehouse.
const RESIDENTIAL_HOUSING := 775.0
const ENERGY_LEVEL_2_MULT := 2.0

# Corara. Coordinates are longitude and latitude in degrees.
# The surveyed feature shares keep the course economy independent of GPU noise.
const SITES := {
	"city": {"position": Vector2(256.40625, -0.46875), "shares": {}},
	"residential": {"position": Vector2(258.28125, 9.84375), "shares": {"terrain_plain": 1.0}},
	"energy": {"position": Vector2(258.28125, -10.78125), "shares": {"terrain_mountain": 1.0, "terrain_geothermal": 1.0}},
	"commercial": {"position": Vector2(247.03125, 7.03125), "shares": {"terrain_plain": 1.0, "terrain_river": 0.5}},
	"science": {"position": Vector2(268.59375, -3.28125), "shares": {"terrain_lakeside": 1.0, "terrain_mountain": 0.5}},
	"production": {"position": Vector2(247.03125, -5.15625), "shares": {"terrain_mountain": 1.0, "terrain_forest": 1.0}},
}
const PREVIOUS_CITY := Vector2(254.53125, -0.46875)

static func prepare_course(pd: PlanetData) -> void:
	if not ColonyTutorial.is_simulation() or not is_course_world(pd) or uses_fixed_course(pd):
		return
	var city := ColonyTutorial.host(pd, "city")
	if city != null and pd.custom_pois.size() > 1:
		return
	GameState.story_flags.erase(PLAN)
	GameState.story_flags[FIXED_COURSE] = true
	# A Capital on its own can be moved without disturbing later course steps.
	if city != null:
		var position: Vector2 = SITES["city"]["position"]
		city.lon_deg = position.x
		city.lat_deg = position.y
		city.manual_position = true
		city.terrain = -1
		city.resource_tags = {}
		city.site_features = {}

static func uses_fixed_course(pd: PlanetData) -> bool:
	return GameState.story_flags.has(FIXED_COURSE) and ColonyTutorial.is_simulation() and is_course_world(pd)

static func uses_previous_plan() -> bool:
	var saved: Dictionary = GameState.story_flags.get(PLAN, {})
	var site: Vector2 = saved.get("city", Vector2.INF)
	var previous := Vector2(deg_to_rad(PREVIOUS_CITY.x), deg_to_rad(PREVIOUS_CITY.y))
	return site.is_equal_approx(previous)

static func course_site(def: DistrictDef) -> Vector2:
	if def != null:
		for kind: String in SITES:
			if int(ColonyTutorial.DISTRICTS[kind]) == def.id:
				return _site(kind)
	return Vector2.INF

static func course_geography(pd: PlanetData, lon: float, lat: float) -> Dictionary:
	if uses_fixed_course(pd):
		var point := Vector2(fposmod(lon, TAU), lat)
		for kind: String in SITES:
			if point.is_equal_approx(_site(kind)):
				return SITES[kind]
	return {}

static func is_course_world(pd: PlanetData) -> bool:
	return pd != null and pd.seed == SessionPrep.tutorial_seed() \
		and pd.planet_type == PlanetData.Type.TERRAN and GameState.world_gen == FIXED_WORLD_GEN

static func _site(kind: String) -> Vector2:
	var degrees: Vector2 = SITES[kind]["position"]
	return Vector2(deg_to_rad(degrees.x), deg_to_rad(degrees.y))

static func surface_center(pd: PlanetData) -> Vector2:
	return _site("city") if is_course_world(pd) else Vector2.INF

static func configure_terrain_shader(mat: ShaderMaterial, pd: PlanetData) -> void:
	if not is_course_world(pd):
		return
	mat.set_shader_parameter("course_surface_enabled", true)
	mat.set_shader_parameter("course_sea_level", pd.sea_level)
	mat.set_shader_parameter("course_capital", _normal(_site("city")))
	mat.set_shader_parameter("course_energy", _normal(_site("energy")))
	mat.set_shader_parameter("course_production", _normal(_site("production")))
	mat.set_shader_parameter("course_lake", _normal(_site("science") + Vector2(deg_to_rad(1.8), 0.0)))

static func _normal(site: Vector2) -> Vector3:
	return Vector3(sin(site.x) * cos(site.y), -sin(site.y), cos(site.x) * cos(site.y))

static func marker(site: Vector2, pd: PlanetData) -> Dictionary:
	return {"lon": site.x, "lat": site.y, "r": deg_to_rad(TerrainSampler.min_spacing_deg(pd)) * 0.47}

# Used when resuming an older course without a complete saved plan.
static func wind_cells(pd: PlanetData) -> Array:
	return FeatureMap.cells_with(pd.seed, FeatureMap.F.MOUNTAIN)
