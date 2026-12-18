class_name MulletRagdoll
extends Node3D
## A fish ragdoll made of plain RigidBody3D segments joined by Generic6DOFJoint3D.
##
## Each segment follows one spine bone of the skinned mullet model. Its collision
## hull is fitted to the mesh vertices that are skinned mostly to that bone, or to
## a descendant bone that has no segment of its own, so collisions match the
## visible mesh. Every frame the skeleton pose is rebuilt from the segment bodies,
## so the mesh follows whatever moves the bodies: the live simulation or a replay
## that writes recorded transforms back into them.
##
## Plain rigid bodies are used instead of PhysicalBone3D so that every simulated
## object in the scene can be recorded, frozen, scrubbed and restored (including
## velocities and sleep state) through the same RigidBody3D interface.

## Bones that get their own rigid segment, ordered from the root outwards. Bones
## not listed are carried rigidly by their nearest listed ancestor.
@export var segment_bones: PackedStringArray = [
	"spine.003", "spine.008", "spine.005", "spine.006", "spine.007",
	"spine.002", "spine.001", "spine",
]
## Thin fins whose vertices are left out of the collision hulls. They stay visual only.
@export var hull_excluded_bones: PackedStringArray = [
	"mid_fin.Top", "mid_fin.Bot", "top_fin", "top_fin.001",
	"side_fin.L", "side_fin.L.001", "side_fin.R", "side_fin.R.001",
	"chest_fin.Bot.L", "chest_fin.Bot.R",
]
## Total mass in kilograms, shared among segments in proportion to their size.
@export var total_mass := 1.3
## Number of sample directions used to pick hull vertices; the hull has at most this many points.
@export_range(16, 256) var hull_directions := 96
@export_group("Joint limits (degrees)")
## Side-to-side bend per joint (rotation about the dorsoventral axis).
@export_range(0.0, 90.0) var lateral_limit := 24.0
## Up-down bend per joint (rotation about the lateral axis).
@export_range(0.0, 90.0) var dorsal_limit := 10.0
## Twist per joint (rotation about the spine).
@export_range(0.0, 45.0) var twist_limit := 5.0
@export_group("Body")
## Angular spring that pulls each joint back towards the straight rest pose (N·m/rad). 0 disables it.
@export var bend_stiffness := 0.04
@export var bend_damping := 0.004
@export var linear_damp := 0.05
@export var angular_damp := 1.5
@export var physics_material: PhysicsMaterial
@export_flags_3d_physics var collision_layer := 4
@export_flags_3d_physics var collision_mask := 7

@onready var skeleton: Skeleton3D = find_child("Skeleton3D") as Skeleton3D

## Segment bodies, root first. Valid after _ready().
var segments: Array[RigidBody3D] = []
## Centre of mass of each segment, in that segment's local space.
var segment_centers: PackedVector3Array = []

var _segment_bone: PackedInt32Array = []
## Index of the nearest ancestor segment of each segment (-1 for the root).
var _parent_segment: PackedInt32Array = []
## Rest transform from the parent segment's bone frame to this segment bone's parent frame.
var _parent_offset: Array[Transform3D] = []

## Shapes and masses depend only on the mesh and the settings above; they are
## computed once and shared by every fish.
static var _shape_cache := {}


func _ready() -> void:
	assert(skeleton != null, "MulletRagdoll needs a Skeleton3D below it.")
	skeleton.reset_bone_poses()
	_build()


func _process(_delta: float) -> void:
	sync_skeleton()


## Writes the skeleton pose from the current segment body transforms.
func sync_skeleton() -> void:
	if segments.is_empty():
		return
	var skeleton_inverse := skeleton.global_transform.affine_inverse()
	var to_bone_scale := Vector3.ONE * _skeleton_scale()
	var globals: Array[Transform3D] = []
	globals.resize(segments.size())
	for k in segments.size():
		# Bodies are unscaled; the bone frame carries the model scale.
		globals[k] = skeleton_inverse * segments[k].global_transform.scaled_local(to_bone_scale)
	for k in segments.size():
		var local_pose := globals[k]
		var parent := _parent_segment[k]
		if parent >= 0:
			local_pose = (globals[parent] * _parent_offset[k]).affine_inverse() * globals[k]
		skeleton.set_bone_pose(_segment_bone[k], local_pose.orthonormalized())


## Every RigidBody3D of this fish, root segment first.
func get_bodies() -> Array[RigidBody3D]:
	return segments


func _skeleton_scale() -> float:
	return skeleton.global_transform.basis.get_scale().x


func _build() -> void:
	var data := _get_segment_data()
	var bodies_root := Node3D.new()
	bodies_root.name = "Segments"
	add_child(bodies_root)
	var joints_root := Node3D.new()
	joints_root.name = "Joints"
	add_child(joints_root)

	for k in segment_bones.size():
		var bone := skeleton.find_bone(segment_bones[k])
		_segment_bone.append(bone)
		# Nearest ancestor that is also a segment, and the rest offset to reach this bone's parent.
		var parent_segment := -1
		var offset := Transform3D.IDENTITY
		var walker := skeleton.get_bone_parent(bone)
		while walker >= 0:
			var found := _segment_bone.find(walker)
			if found >= 0:
				parent_segment = found
				break
			offset = skeleton.get_bone_rest(walker) * offset
			walker = skeleton.get_bone_parent(walker)
		assert(k == 0 or parent_segment >= 0, "Segment bones must be listed parents first.")
		_parent_segment.append(parent_segment)
		_parent_offset.append(offset)

		var body := RigidBody3D.new()
		body.name = "Segment_" + segment_bones[k].replace(".", "_")
		body.mass = data.masses[k]
		body.continuous_cd = true
		body.linear_damp = linear_damp
		body.angular_damp = angular_damp
		body.physics_material_override = physics_material
		body.collision_layer = collision_layer
		body.collision_mask = collision_mask
		var shape_node := CollisionShape3D.new()
		shape_node.shape = data.shapes[k]
		shape_node.position = data.centers[k]
		body.add_child(shape_node)
		bodies_root.add_child(body)
		body.global_transform = _bone_world_transform(bone)
		segments.append(body)
		segment_centers.append(data.centers[k])

	for k in range(1, segments.size()):
		_add_joint(joints_root, segments[_parent_segment[k]], segments[k], _bone_world_transform(_segment_bone[k]))

	# Segments of one fish never collide with each other; the joints keep them apart.
	for a in segments.size():
		for b in range(a + 1, segments.size()):
			segments[a].add_collision_exception_with(segments[b])


func _add_joint(parent_node: Node3D, body_a: RigidBody3D, body_b: RigidBody3D, bone_frame: Transform3D) -> void:
	var joint := Generic6DOFJoint3D.new()
	joint.name = "Joint_" + body_b.name.trim_prefix("Segment_")
	parent_node.add_child(joint)
	# Jolt twists about the joint X axis, so map: X = along the bone (bone Y),
	# Y = dorsoventral axis (bone Z), Z = lateral axis (bone X).
	var b := bone_frame.basis
	joint.global_transform = Transform3D(Basis(b.y, b.z, b.x), bone_frame.origin)
	var limits := {
		"x": deg_to_rad(twist_limit),
		"y": deg_to_rad(lateral_limit),
		"z": deg_to_rad(dorsal_limit),
	}
	for axis: String in limits:
		var limit: float = limits[axis]
		joint.call("set_flag_" + axis, Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_LIMIT, true)
		joint.call("set_param_" + axis, Generic6DOFJoint3D.PARAM_ANGULAR_LOWER_LIMIT, -limit)
		joint.call("set_param_" + axis, Generic6DOFJoint3D.PARAM_ANGULAR_UPPER_LIMIT, limit)
		if bend_stiffness > 0.0:
			joint.call("set_flag_" + axis, Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_SPRING, true)
			joint.call("set_param_" + axis, Generic6DOFJoint3D.PARAM_ANGULAR_SPRING_STIFFNESS, bend_stiffness)
			joint.call("set_param_" + axis, Generic6DOFJoint3D.PARAM_ANGULAR_SPRING_DAMPING, bend_damping)
	joint.node_a = joint.get_path_to(body_a)
	joint.node_b = joint.get_path_to(body_b)


## World transform of a bone in the current pose, with the model scale removed.
func _bone_world_transform(bone: int) -> Transform3D:
	var t := skeleton.global_transform * skeleton.get_bone_global_pose(bone)
	return t.orthonormalized()


## Collision shapes, local centres and masses for each segment.
func _get_segment_data() -> Dictionary:
	var mesh_instance := _find_skinned_mesh()
	var scale_factor := _skeleton_scale()
	var key := "%s|%s|%s|%.4f|%.4f|%d" % [mesh_instance.mesh.resource_path, segment_bones,
			hull_excluded_bones, scale_factor, total_mass, hull_directions]
	if _shape_cache.has(key):
		return _shape_cache[key]

	var bone_count := skeleton.get_bone_count()
	# Which segment owns each bone's vertices (-1: excluded from hulls).
	var owner_of := PackedInt32Array()
	owner_of.resize(bone_count)
	owner_of.fill(-1)
	for bone in _bones_parents_first():
		var bone_name := skeleton.get_bone_name(bone)
		var seg := segment_bones.find(bone_name)
		if seg >= 0:
			owner_of[bone] = seg
		elif hull_excluded_bones.has(bone_name):
			owner_of[bone] = -1
		else:
			var parent := skeleton.get_bone_parent(bone)
			owner_of[bone] = owner_of[parent] if parent >= 0 else -1

	# Skin bind index -> skeleton bone, and the rest-pose skinning transform of
	# each bind (mesh space -> skeleton space). The bind poses need not be the
	# inverse bone rests (here they include the armature offset), so skin with
	# them exactly as the renderer does.
	var skin := mesh_instance.skin
	var bind_to_bone := PackedInt32Array()
	var bind_to_skeleton: Array[Transform3D] = []
	for i in skin.get_bind_count():
		var bone := skin.get_bind_bone(i)
		if bone < 0:
			bone = skeleton.find_bone(skin.get_bind_name(i))
		bind_to_bone.append(bone)
		bind_to_skeleton.append(skeleton.get_bone_global_rest(bone) * skin.get_bind_pose(i))

	# Skeleton space -> segment bone space, scaled to world units.
	var to_segment: Array[Transform3D] = []
	for seg in segment_bones.size():
		var bone := skeleton.find_bone(segment_bones[seg])
		to_segment.append(Transform3D(Basis.from_scale(Vector3.ONE * scale_factor), Vector3.ZERO)
				* skeleton.get_bone_global_rest(bone).affine_inverse())

	var points: Array[PackedVector3Array] = []
	points.resize(segment_bones.size())
	var arrays := mesh_instance.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var per_vertex := bones.size() / vertices.size()
	for v in vertices.size():
		var best_bind := -1
		var best_weight := 0.0
		for j in per_vertex:
			var w := weights[v * per_vertex + j]
			if w > best_weight:
				best_weight = w
				best_bind = bones[v * per_vertex + j]
		if best_bind < 0:
			continue
		var seg := owner_of[bind_to_bone[best_bind]]
		if seg >= 0:
			points[seg].append(to_segment[seg] * (bind_to_skeleton[best_bind] * vertices[v]))

	var directions := _fibonacci_sphere(hull_directions)
	var shapes: Array[Shape3D] = []
	var centers := PackedVector3Array()
	var volumes := PackedFloat32Array()
	for seg in segment_bones.size():
		var cloud := points[seg]
		assert(cloud.size() >= 4, "Segment %s has no vertices." % segment_bones[seg])
		var center := Vector3.ZERO
		for p in cloud:
			center += p
		center /= cloud.size()
		var hull := PackedVector3Array()
		var chosen := {}
		for dir in directions:
			var best := 0
			var best_dot := -INF
			for i in cloud.size():
				var d := cloud[i].dot(dir)
				if d > best_dot:
					best_dot = d
					best = i
			if not chosen.has(best):
				chosen[best] = true
				hull.append(cloud[best] - center)
		var shape := ConvexPolygonShape3D.new()
		shape.points = hull
		shapes.append(shape)
		centers.append(center)
		var bounds := AABB(hull[0], Vector3.ZERO)
		for p in hull:
			bounds = bounds.expand(p)
		volumes.append(bounds.get_volume())

	var total_volume := 0.0
	for v in volumes:
		total_volume += v
	var masses := PackedFloat32Array()
	for v in volumes:
		masses.append(maxf(total_mass * v / total_volume, 0.02))

	var data := {"shapes": shapes, "centers": centers, "masses": masses}
	_shape_cache[key] = data
	return data


func _find_skinned_mesh() -> MeshInstance3D:
	for child in skeleton.get_children():
		if child is MeshInstance3D and child.skin != null:
			return child
	assert(false, "No skinned MeshInstance3D under the skeleton.")
	return null


func _bones_parents_first() -> PackedInt32Array:
	var order := PackedInt32Array()
	var stack := Array(skeleton.get_parentless_bones())
	while not stack.is_empty():
		var bone: int = stack.pop_back()
		order.append(bone)
		stack.append_array(Array(skeleton.get_bone_children(bone)))
	return order


static func _fibonacci_sphere(count: int) -> PackedVector3Array:
	var result := PackedVector3Array()
	var golden := PI * (3.0 - sqrt(5.0))
	for i in count:
		var y := 1.0 - 2.0 * (i + 0.5) / count
		var r := sqrt(1.0 - y * y)
		result.append(Vector3(cos(golden * i) * r, y, sin(golden * i) * r))
	return result
