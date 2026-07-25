shader_type canvas_item;

// 0.0 = invisible, 1.0 = fully visible. Set from script when the player
// takes damage, then tweened back down to 0.
uniform float intensity : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 centered_uv = UV - vec2(0.5);
	// Correct for non-square viewports so the vignette is round, not oval.
	centered_uv.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;

	float dist = length(centered_uv);
	// Keep the center of the screen clear; only the outer edges tint red.
	float vignette = smoothstep(0.45, 0.9, dist);

	COLOR = vec4(0.6, 0.0, 0.0, vignette * intensity * 0.55);
}
