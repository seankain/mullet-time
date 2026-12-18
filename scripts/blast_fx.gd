class_name BlastFx
extends Node3D
## Shows a short shockwave and flash for each blast event close to the current
## time. It is driven by time rather than spawned, so it replays and scrubs
## along with the recording.

const POOL_SIZE := 4
const WAVE_SHADER := preload("res://shaders/blast_wave.gdshader")

@export var duration := 0.45
@export var color := Color(1.0, 0.8, 0.45)
@export var flash_energy := 2.0

var _shells: Array[MeshInstance3D] = []
var _lights: Array[OmniLight3D] = []


func _ready() -> void:
	var sphere := SphereMesh.new()
	sphere.radial_segments = 32
	sphere.rings = 16
	for i in POOL_SIZE:
		var material := ShaderMaterial.new()
		material.shader = WAVE_SHADER
		material.set_shader_parameter("color", color)
		var shell := MeshInstance3D.new()
		shell.mesh = sphere
		shell.material_override = material
		shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shell.visible = false
		add_child(shell)
		_shells.append(shell)
		var light := OmniLight3D.new()
		light.light_color = color
		light.visible = false
		add_child(light)
		_lights.append(light)


## Updates the effects for the given time. Events need "tick", "position" and "radius".
func show_at(events: Array[Dictionary], now_tick: float, tick_seconds: float) -> void:
	var used := 0
	for event in events:
		if used == POOL_SIZE:
			break
		var age: float = (now_tick - event.tick) * tick_seconds
		if age < 0.0 or age > duration:
			continue
		var t := age / duration
		var fade := (1.0 - t) * (1.0 - t)
		var shell := _shells[used]
		shell.position = event.position
		var radius: float = event.radius
		shell.scale = Vector3.ONE * maxf(radius * (1.0 - pow(1.0 - t, 3.0)), 0.001)
		(shell.material_override as ShaderMaterial).set_shader_parameter("intensity", 2.5 * fade)
		shell.visible = true
		var light := _lights[used]
		# Omni attenuation scales with 1 / distance, so the light sits well above
		# the blast to avoid saturating nearby surfaces, and fades faster than the shell.
		light.position = event.position + Vector3.UP * 0.3
		light.omni_range = radius * 3.0 + 0.3
		light.light_energy = flash_energy * fade * fade
		light.visible = true
		used += 1
	for i in range(used, POOL_SIZE):
		_shells[i].visible = false
		_lights[i].visible = false
