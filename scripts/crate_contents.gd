class_name CrateContents
extends Node3D
## Spawns the fish and ice that fill the crate: a bed of ice, layers of fish
## lying on their sides, ice between the layers and a scattering on top.
##
## This node's origin is the centre of the crate's interior floor. Objects are
## placed with small gaps and the scene settles them under gravity afterwards
## (see Main), so placement only has to avoid overlaps.

@export var fish_scene: PackedScene
@export var ice_scene: PackedScene
## Usable interior of the crate: x = length, y = depth, z = width.
@export var interior_size := Vector3(0.88, 0.5, 0.64)
@export_range(0, 4) var fish_layers := 2
@export_range(1, 6) var fish_per_layer := 4
## Vertical space reserved for one layer of fish lying on their sides.
@export var fish_layer_height := 0.075
@export_range(0.02, 0.1, 0.001, "suffix:m") var ice_size := 0.055
## Random variation of each cube's size, as a fraction of ice_size.
@export_range(0.0, 0.5) var ice_size_jitter := 0.15
@export_range(0, 3) var ice_bed_layers := 1
## Fraction of grid cells that get a cube between fish layers.
@export_range(0.0, 1.0) var ice_between_fill := 0.5
## Fraction of grid cells that get a cube on top of the last fish layer.
@export_range(0.0, 1.0) var ice_top_fill := 0.75
@export var random_seed := 7

var fish: Array[MulletRagdoll] = []
var ice: Array[IceCube] = []


## Spawns everything. Call once, after this node is in the tree.
func build() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed
	var pitch := ice_size * (1.0 + ice_size_jitter) * 1.08
	var cells_x := int(interior_size.x / pitch)
	var cells_z := int(interior_size.z / pitch)

	var y := 0.0
	for layer in ice_bed_layers:
		_spawn_ice_layer(rng, y + pitch * 0.5, cells_x, cells_z, pitch, 1.0)
		y += pitch
	for layer in fish_layers:
		y += 0.01
		_spawn_fish_layer(rng, y + fish_layer_height * 0.5, layer)
		y += fish_layer_height
		var fill := ice_top_fill if layer == fish_layers - 1 else ice_between_fill
		_spawn_ice_layer(rng, y + pitch * 0.5, cells_x, cells_z, pitch, fill)
		y += pitch


## All rigid bodies in a fixed order: fish segments, then ice.
func get_bodies() -> Array[RigidBody3D]:
	var bodies: Array[RigidBody3D] = []
	for f in fish:
		bodies.append_array(f.get_bodies())
	for cube in ice:
		bodies.append(cube)
	return bodies


## Local centre of mass of each body from get_bodies(), in the body's own space.
func get_body_centers() -> PackedVector3Array:
	var centers := PackedVector3Array()
	for f in fish:
		centers.append_array(f.segment_centers)
	for cube in ice:
		centers.append(Vector3.ZERO)
	return centers


## Settings that determine the spawned layout, used to validate a baked layout.
func describe() -> String:
	return "fish %dx%d h%.3f | ice %.3f j%.2f bed%d mid%.2f top%.2f | %s | seed %d" % [
		fish_layers, fish_per_layer, fish_layer_height, ice_size, ice_size_jitter,
		ice_bed_layers, ice_between_fill, ice_top_fill, interior_size, random_seed]


func _spawn_ice_layer(rng: RandomNumberGenerator, center_y: float, cells_x: int, cells_z: int,
		pitch: float, fill: float) -> void:
	var origin := Vector3(-(cells_x - 1) * pitch * 0.5, center_y, -(cells_z - 1) * pitch * 0.5)
	for ix in cells_x:
		for iz in cells_z:
			if rng.randf() >= fill:
				continue
			var cube: IceCube = ice_scene.instantiate()
			cube.size = ice_size * (1.0 + rng.randf_range(-ice_size_jitter, ice_size_jitter))
			var jitter := (pitch - cube.size) * 0.4
			cube.position = origin + Vector3(ix * pitch + rng.randf_range(-jitter, jitter), 0.0,
					iz * pitch + rng.randf_range(-jitter, jitter))
			cube.rotation = Vector3(rng.randf_range(-0.15, 0.15), rng.randf() * TAU, rng.randf_range(-0.15, 0.15))
			cube.name = "Ice%03d" % ice.size()
			add_child(cube)
			ice.append(cube)


func _spawn_fish_layer(rng: RandomNumberGenerator, center_y: float, layer: int) -> void:
	var lane_width := interior_size.z / fish_per_layer
	for i in fish_per_layer:
		var heading := 1.0 if (i + layer) % 2 == 0 else -1.0
		# Lying on its side: the fish's lateral axis points up, its head along +/-x
		# and its back towards +/-z.
		var lateral := Vector3.UP
		var forward := Vector3(heading, 0.0, 0.0)
		var basis := Basis(lateral, forward.cross(lateral), forward)
		basis = Basis(Vector3.UP, rng.randf_range(-0.08, 0.08)) * basis
		var along := heading * interior_size.x * 0.12 + rng.randf_range(-0.03, 0.03)
		var across := -interior_size.z * 0.5 + lane_width * (i + 0.5)
		var f: MulletRagdoll = fish_scene.instantiate()
		f.transform = Transform3D(basis, Vector3(along, center_y, across))
		f.name = "Mullet%02d" % fish.size()
		add_child(f)
		fish.append(f)
