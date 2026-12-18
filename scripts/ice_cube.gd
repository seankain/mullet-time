class_name IceCube
extends RigidBody3D
## One ice cube. The mesh, collision box and mass all follow `size`.

## Edge length of the mesh in ice_cube_Cube.res, in metres.
const MESH_EDGE := 0.0203
## The mesh has rounded edges, so the collision box is a little smaller than its bounds.
const COLLISION_FRACTION := 0.9
const ICE_DENSITY := 917.0

## Edge length of the cube in metres.
@export_range(0.005, 0.2, 0.001, "suffix:m") var size := 0.05:
	set(value):
		size = value
		if is_node_ready():
			_apply_size()

@onready var _mesh: MeshInstance3D = $MeshInstance3D
@onready var _collision: CollisionShape3D = $CollisionShape3D


func _ready() -> void:
	_apply_size()


func _apply_size() -> void:
	_mesh.scale = Vector3.ONE * (size / MESH_EDGE)
	var edge := size * COLLISION_FRACTION
	var box := BoxShape3D.new()
	box.size = Vector3.ONE * edge
	_collision.shape = box
	mass = ICE_DENSITY * edge * edge * edge
