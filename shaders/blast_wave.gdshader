shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled;

// A glowing shell that is brightest at its silhouette.
uniform vec4 color : source_color = vec4(1.0, 0.8, 0.45, 1.0);
uniform float intensity : hint_range(0.0, 4.0) = 1.0;

void fragment() {
	float rim = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.5);
	ALBEDO = color.rgb;
	ALPHA = clamp(rim * intensity, 0.0, 1.0);
}
