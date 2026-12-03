class_name TerrainSampler
extends RefCounted

## Reads the terrain under a (lon, lat) point on a planet.
## Mirrors the height bands of the planet shaders, so what the player sees
## under the cursor is what the game logic gets.
##
## Usage:
##   var t: Dictionary = TerrainSampler.sample(data, lon_rad, lat_rad)
##   t.terrain  → TerrainSampler.Terrain
##   t.coastal  → bool (land with water close by)
##   t.height   → float (height relative to sea level; 0 for non-rocky bodies)

enum Terrain {
	DEEP_OCEAN, OCEAN, SHALLOWS, COAST, LOWLANDS, HIGHLANDS, MOUNTAINS, POLAR,
	MARIA,       # moon: dark basalt plains
	CLOUD_DECK,  # gas giant: no solid surface
	REGOLITH,    # asteroid: loose rubble everywhere
}

## Height (above sea level) where land visibly begins — below it the shader
## still paints shallow water. Shared by placement, resources, roads and the
## settlement mask in planet_rocky.gdshader.
const SHORE_H: float = 0.10
## Height where green land begins (above the sand band). Roads only run on green.
const GREEN_H: float = 0.12

## The world generator's placement band (geography shares, lakes, the polar
## Tundra): kept as it is, worlds would change otherwise.
const MAX_PLACE_LAT_DEG: float = 70.0
## Districts can't be placed beyond this latitude (11.11: was 70°, "too close to
## the pole" blocked good Tundra land): where roads still reach
## (RoadNetwork.LAT_LIMIT, 1.40 rad ≈ 80°), less a margin.
const MAX_SITE_LAT_DEG: float = 78.0
## Minimum angular distance between two surface districts.
const MIN_SPACING_DEG: float = 4.0
## Districts whose settlements are within this gap of each other are neighbours.
const NEIGHBOR_GAP_DEG: float = 9.0

## Radius of a fresh settlement (PlanetaryView grows it with its buildings).
const SETTLE_BASE_DEG: float = 0.9
const SETTLE_SIZE_DEG: float = 1.1
const CAPITAL_SIZE_PER_LEVEL: float = 1.2
## A City's reach grows by this for every level its Capital District has.
const CITY_REACH_PER_LV_DEG: float = 3.0

## How far beyond its settlements a City's districts may be placed, in degrees
## (`city_level` = its Capital District's level).
static func city_reach_deg(data: PlanetData, city_level: int) -> float:
	return (SETTLE_BASE_DEG + NEIGHBOR_GAP_DEG * 1.3 + CITY_REACH_PER_LV_DEG * float(maxi(city_level, 1) - 1)) \
		* body_scale(data)

## Settlements keep their real size in km: on a small body (the Moon) the same
## town covers more degrees. 1 for Earth-sized worlds (planet_size ≥ 0.8).
static func body_scale(data: PlanetData) -> float:
	if data == null:
		return 1.0
	return clampf(0.8 / maxf(data.planet_size, 0.05), 1.0, 3.5)

static func min_spacing_deg(data: PlanetData) -> float:
	return MIN_SPACING_DEG * body_scale(data)

## Settlement growth from completed buildings and Capital upgrades.
static func settlement_size(data: PlanetData, poi: POIData) -> float:
	var pp := GameState.get_planet(data.seed)
	if pp == null:
		return 0.0
	var total := 0.0
	if poi.is_city():
		total = CAPITAL_SIZE_PER_LEVEL * float(int(pp.district_levels.get(poi.label, 1)) - 1 \
			+ Leveling.city_level(pp, poi) - 1)
	for b: Dictionary in pp.buildings_in_district(poi.label):
		if b.get("constructing", false):
			continue
		var def := BuildingDef.find(b.get("building_id", ""))
		var weight := def.settlement_weight() if def != null else 0.5
		total += weight * float(b.get("amount", 1))
	return total

static func territory_radius_deg(data: PlanetData, poi: POIData) -> float:
	var scale := body_scale(data)
	if poi.constructing:
		return SETTLE_BASE_DEG * 0.7 * scale
	return (SETTLE_BASE_DEG + SETTLE_SIZE_DEG * sqrt(settlement_size(data, poi))) * scale

## How far to look for water when deciding if a land point is coastal.
const COAST_PROBE_DEG: float = 4.0

static func sample(data: PlanetData, lon: float, lat: float) -> Dictionary:
	match PlanetData.get_shader_type(data.planet_type):
		PlanetData.ShaderType.GAS:
			return {"terrain": Terrain.CLOUD_DECK, "coastal": false, "height": 0.0}
		PlanetData.ShaderType.ASTEROID:
			return {"terrain": Terrain.REGOLITH, "coastal": false, "height": 0.0}
		PlanetData.ShaderType.MOON:
			return {"terrain": _moon_terrain(data, lon, lat), "coastal": false, "height": 0.0}

	var h := _height(data, lon, lat)
	var terrain := _rocky_terrain(h, lat)
	var coastal := false
	if is_dry(terrain) and terrain != Terrain.POLAR:
		coastal = terrain == Terrain.COAST or _water_nearby(data, lon, lat)
	return {"terrain": terrain, "coastal": coastal, "height": h}

## Height bands copied from planet_rocky.gdshader.
static func _rocky_terrain(h: float, lat: float) -> Terrain:
	# Shader paints ice from |lat| ≈ 77° (smoothstep 0.78–0.94 of the pole).
	if absf(lat) / (PI * 0.5) > 0.86:
		return Terrain.POLAR
	if h < -0.12: return Terrain.DEEP_OCEAN
	if h <  0.00: return Terrain.OCEAN
	if h <  SHORE_H: return Terrain.SHALLOWS
	if h <  0.12: return Terrain.COAST
	if h <  0.26: return Terrain.LOWLANDS
	if h <  0.38: return Terrain.HIGHLANDS
	return Terrain.MOUNTAINS

static func _height(data: PlanetData, lon: float, lat: float) -> float:
	if TutorialSites.is_course_world(data) and TerrainMap.has_map(data.seed):
		return TerrainMap.value(data.seed, lon, lat) - data.sea_level
	return PlanetNoise.height_class(lon, lat, data.seed, data.sea_level,
		data.terrain_roughness, data.continent_scale)

## Mirrors the mare mask in planet_moon.gdshader.
static func _moon_terrain(data: PlanetData, lon: float, lat: float) -> Terrain:
	var mare_n: float
	if TerrainMap.has_map(data.seed, TerrainMap.Mode.MOON):
		mare_n = TerrainMap.value(data.seed, lon, lat)
	else:
		var n := Vector3(sin(lon) * cos(lat), -sin(lat), cos(lon) * cos(lat))
		mare_n = PlanetNoise.fbm3(n * data.terrain_roughness * 1.8, 4, data.seed)
	return Terrain.MARIA if mare_n < -0.015 else Terrain.HIGHLANDS

static func _water_nearby(data: PlanetData, lon: float, lat: float) -> bool:
	var r := deg_to_rad(COAST_PROBE_DEG)
	for i in 8:
		var a := TAU * float(i) / 8.0
		var plat := clampf(lat + sin(a) * r, -PI * 0.5, PI * 0.5)
		var plon := lon + cos(a) * r / maxf(cos(lat), 0.2)
		if _height(data, plon, plat) < SHORE_H:
			return true
	return false

static func is_dry(t: Terrain) -> bool:
	return t not in [Terrain.DEEP_OCEAN, Terrain.OCEAN, Terrain.SHALLOWS, Terrain.CLOUD_DECK]

static func is_water(t: Terrain) -> bool:
	return t in [Terrain.DEEP_OCEAN, Terrain.OCEAN, Terrain.SHALLOWS]

## Whether a point with this terrain satisfies a district's placement rule.
static func fits_placement(t: Dictionary, placement: LocationFinder.Placement) -> bool:
	var terrain: Terrain = t["terrain"]
	match placement:
		LocationFinder.Placement.LAND:  return is_dry(terrain) or terrain == Terrain.CLOUD_DECK
		LocationFinder.Placement.SEA:   return is_water(terrain) or terrain == Terrain.CLOUD_DECK
		LocationFinder.Placement.COAST: return t["coastal"] or terrain == Terrain.SHALLOWS \
				or terrain == Terrain.CLOUD_DECK
		_:                              return true

static func placement_label(placement: LocationFinder.Placement) -> String:
	match placement:
		LocationFinder.Placement.LAND:  return "land"
		LocationFinder.Placement.SEA:   return "water"
		LocationFinder.Placement.COAST: return "a coastline"
		_:                              return "any terrain"

## Player-facing name. Rocky worlds reuse the same height bands but their
## "oceans" are dunes, lava or dust depending on the planet type.
static func label(t: Terrain, planet_type: PlanetData.Type) -> String:
	match planet_type:
		PlanetData.Type.ARID:
			match t:
				Terrain.DEEP_OCEAN: return "Salt Basin"
				Terrain.OCEAN:      return "Dune Sea"
				Terrain.SHALLOWS:   return "Dry Flats"
				Terrain.COAST:      return "Basin Rim"
				Terrain.LOWLANDS:   return "Badlands"
				Terrain.HIGHLANDS:  return "Mesas"
		PlanetData.Type.VOLCANIC:
			match t:
				Terrain.DEEP_OCEAN: return "Lava Lake"
				Terrain.OCEAN:      return "Lava Sea"
				Terrain.SHALLOWS:   return "Cooling Crust"
				Terrain.COAST:      return "Lava Shore"
				Terrain.LOWLANDS:   return "Ash Plains"
				Terrain.HIGHLANDS:  return "Basalt Ridges"
		PlanetData.Type.ICE:
			match t:
				Terrain.DEEP_OCEAN: return "Deep Ice Sea"
				Terrain.OCEAN:      return "Ice Sea"
				Terrain.SHALLOWS:   return "Pack Ice"
				Terrain.LOWLANDS:   return "Tundra"
		PlanetData.Type.BARREN:
			match t:
				Terrain.DEEP_OCEAN: return "Deep Basin"
				Terrain.OCEAN:      return "Basin"
				Terrain.SHALLOWS:   return "Dust Flats"
				Terrain.COAST:      return "Basin Rim"
				Terrain.LOWLANDS:   return "Rock Plains"
	match t:
		Terrain.DEEP_OCEAN: return "Deep Ocean"
		Terrain.OCEAN:      return "Ocean"
		Terrain.SHALLOWS:   return "Shallows"
		Terrain.COAST:      return "Coast"
		Terrain.LOWLANDS:   return "Lowlands"
		Terrain.HIGHLANDS:  return "Highlands"
		Terrain.MOUNTAINS:  return "Mountains"
		Terrain.POLAR:      return "Polar Ice"
		Terrain.MARIA:      return "Maria"
		Terrain.CLOUD_DECK: return "Cloud Deck"
		Terrain.REGOLITH:   return "Regolith"
	return "Unknown"

## Angular distance between two (lon, lat) points, in radians.
static func angular_distance(lon_a: float, lat_a: float, lon_b: float, lat_b: float) -> float:
	var a := Vector3(sin(lon_a) * cos(lat_a), sin(lat_a), cos(lon_a) * cos(lat_a))
	var b := Vector3(sin(lon_b) * cos(lat_b), sin(lat_b), cos(lon_b) * cos(lat_b))
	return acos(clampf(a.dot(b), -1.0, 1.0))

## Minimum distance between two cities, scaled by planet size. With the ±70°
## placement band this fits (simulated, random play) ~2 cities on a moon,
## 2-4 on terran worlds (size 0.85-1.15) and 5-8 on gas giants.
static func city_spacing_deg(data: PlanetData) -> float:
	return clampf(28.0 * pow(maxf(data.planet_size, 0.1), -0.73), 16.0, 45.0)

## Full placement check for a surface district at (lon, lat).
## Returns { ok: bool, reason: String, terrain: Dictionary }.
## `ignore`: settlements left out of the spacing check (a subtree being moved).
static func check_site(data: PlanetData, def: DistrictDef, lon: float, lat: float, ignore: Array = []) -> Dictionary:
	var t := sample(data, lon, lat)
	var result := {"ok": true, "reason": "", "terrain": t}
	if absf(rad_to_deg(lat)) > MAX_SITE_LAT_DEG:
		result.ok = false
		result.reason = "Too close to the pole"
		return result
	if not fits_placement(t, def.placement):
		result.ok = false
		result.reason = "%s must be built on %s" % [def.display_name, placement_label(def.placement)]
		return result
	if def.placement != LocationFinder.Placement.SEA and FeatureMap.is_lake(data.seed, lon, lat):
		result.ok = false
		result.reason = "Can't build on a lake"   # playtest 07.11: lakes are water
		return result
	var min_d := deg_to_rad(min_spacing_deg(data))
	var city_d := deg_to_rad(city_spacing_deg(data))
	for p: POIData in data.custom_pois:
		if p.is_orbital() or ignore.has(p):
			continue
		var d := angular_distance(lon, lat, deg_to_rad(p.lon_deg), deg_to_rad(p.lat_deg))
		if d < min_d:
			result.ok = false
			result.reason = "Too close to %s" % p.shown_name()
			return result
		# a city claims a wide area no other city may be founded in
		if def.is_system_anchor() and p.is_city() and d < city_d:
			result.ok = false
			result.reason = "Too close to %s: cities need room to grow" % p.shown_name()
			return result
	return result
