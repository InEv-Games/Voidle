// The course needs usable ground and land roads at its authored coordinates.
// Share the height adjustment between the visible globe and the terrain bake.
uniform bool course_surface_enabled = false;
uniform float course_sea_level = 0.0;
uniform vec3 course_capital;
uniform vec3 course_energy;
uniform vec3 course_production;
uniform vec3 course_lake;

float course_height(vec3 normal, float raw_height) {
	if (!course_surface_enabled) {
		return raw_height;
	}
	float height = raw_height - course_sea_level;
	float land = smoothstep(cos(radians(20.0)), cos(radians(15.0)), dot(normal, course_capital));
	float lowland = 0.17 + clamp(height, -0.25, 0.5) * 0.08;
	height = mix(height, max(height, lowland), land);
	float ridge = max(dot(normal, course_energy), dot(normal, course_production));
	float mountain = smoothstep(cos(radians(4.0)), cos(radians(1.4)), ridge);
	height = mix(height, max(height, 0.46), mountain);
	float lake = smoothstep(cos(radians(1.45)), cos(radians(0.8)), dot(normal, course_lake));
	return mix(height, -0.06, lake) + course_sea_level;
}
