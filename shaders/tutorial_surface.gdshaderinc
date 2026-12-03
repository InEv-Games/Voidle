// The course needs usable ground and land roads at its authored coordinates.
// Share the height adjustment between the visible globe and the terrain bake.
uniform bool course_surface_enabled = false;
uniform float course_sea_level = 0.0;
uniform vec3 course_capital;
uniform vec3 course_energy;
uniform vec3 course_production;
uniform vec3 course_lake;

float course_ridge(vec2 point, vec2 size, float erosion) {
	float distance_to_crest = length(point / size) + erosion;
	return 1.0 - smoothstep(0.08, 1.13, distance_to_crest);
}

float blend_course_ground(float terrain, float shelf) {
	const float BLEND_HEIGHT = 0.06;
	float overlap = max(BLEND_HEIGHT - abs(terrain - shelf), 0.0) / BLEND_HEIGHT;
	return max(terrain, shelf) + overlap * overlap * BLEND_HEIGHT * 0.25;
}

float course_height(vec3 normal, float raw_height) {
	float region = dot(normal, course_capital);
	if (!course_surface_enabled || region <= 0.86) {
		return raw_height;
	}
	vec3 east = normalize(cross(vec3(0.0, 1.0, 0.0), course_capital));
	vec3 north = cross(east, course_capital);
	vec2 shore = vec2(dot(normal, east), dot(normal, north));
	float relief = fbm3(normal * 6.4 + vec3(9.1, -6.8, 3.4), 3);
	float detail = fbm3(normal * 32.0 + vec3(-4.3, 2.6, 8.1), 2);

	// Grade the shelf through the same height bands as the rest of the coast.
	// The native terrain supplies the smaller variations along the waterline.
	float height = raw_height - course_sea_level;
	vec2 shelf_axes = vec2(shore.x + 0.045 + 0.22 * shore.y, shore.y - 0.012);
	float shelf_distance = length(shelf_axes / vec2(0.41, 0.345)) + 0.16 * relief;
	float shelf_height = mix(0.24, -0.16, smoothstep(0.42, 1.18, shelf_distance));
	shelf_height += 0.38 * height + 0.055 * relief;
	height = blend_course_ground(height, shelf_height);
	// The interior stays above the road threshold between the fixed sites.
	float interior = 1.0 - smoothstep(0.228, 0.365, length(shore));
	float lowland = 0.143 + 0.044 * smoothstep(-0.26, 0.26, relief + 0.50 * detail);
	height = mix(height, blend_course_ground(height, lowland), interior);

	vec3 from_energy = normal - course_energy;
	vec2 energy = vec2(dot(from_energy, east), dot(from_energy, north));
	float energy_ridge = course_ridge(vec2(energy.x + 0.57 * energy.y, energy.y),
		vec2(0.042, 0.091), 0.42 * relief + 0.38 * detail);
	vec3 from_production = normal - course_production;
	vec2 production = vec2(dot(from_production, east), dot(from_production, north));
	float forest_ridge = course_ridge(vec2(production.x, production.y - 0.63 * production.x),
		vec2(0.094, 0.042), -0.44 * relief + 0.34 * detail);
	height += max(energy_ridge * 0.31, forest_ridge * 0.28);

	// A sloping basin gives the lake an uneven shore beside the Science site.
	vec3 from_lake = normal - course_lake;
	vec2 lake = vec2(dot(from_lake, east), dot(from_lake, north));
	float basin = length(vec2(lake.x + 0.31 * lake.y, lake.y) / vec2(0.022, 0.039))
		+ detail * 0.44;
	float water = 1.0 - smoothstep(0.49, 1.10, basin);
	float shaped_height = mix(height, min(height, -0.09), water) + course_sea_level;
	return mix(raw_height, shaped_height, smoothstep(0.86, 0.92, region));
}
