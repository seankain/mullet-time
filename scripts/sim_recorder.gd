class_name SimRecorder
extends RefCounted
## Records the full dynamic state of a fixed list of rigid bodies once per
## physics tick, and writes recorded states back for replay and resume.
##
## A frame is a PackedFloat32Array holding STRIDE floats per body:
##   position (3), rotation quaternion (4), linear velocity (3),
##   angular velocity (3), sleeping flag (1).
## Frames are spaced exactly one physics tick apart. Positions and rotations
## drive replay; velocities and sleep flags let the simulation resume from any
## frame, and velocities also give smooth (Hermite) interpolation between ticks.

const STRIDE := 14
const _SLEEP := 13
## Above this change of velocity across one tick (m/s), interpolation falls back
## to linear, so impacts do not overshoot.
const HERMITE_MAX_DV := 0.5

var bodies: Array[RigidBody3D] = []
## Seconds between frames (one physics tick).
var tick_seconds := 1.0 / 60.0
## Oldest frames are dropped beyond this many.
var max_frames := 2400
var frames: Array[PackedFloat32Array] = []
## Tick number of frames[0]. Increases when old frames are dropped.
var first_tick := 0
## Things that happened at a given tick, e.g. blasts: {"tick": int, ...}.
var events: Array[Dictionary] = []


func _init(p_bodies: Array[RigidBody3D], p_tick_seconds: float, max_seconds: float) -> void:
	bodies = p_bodies
	tick_seconds = p_tick_seconds
	max_frames = maxi(2, int(ceil(max_seconds / tick_seconds - 1e-6)) + 1)


func frame_count() -> int:
	return frames.size()


func last_tick() -> int:
	return first_tick + frames.size() - 1


func frame_at_tick(tick: int) -> PackedFloat32Array:
	return frames[clampi(tick - first_tick, 0, frames.size() - 1)]


## Reads the current state of every body.
## Bodies that are asleep in both `previous` and now are copied from `previous`.
func capture(previous := PackedFloat32Array()) -> PackedFloat32Array:
	var reuse := previous.size() == bodies.size() * STRIDE
	var frame := previous.duplicate() if reuse else PackedFloat32Array()
	if not reuse:
		frame.resize(bodies.size() * STRIDE)
	var i := 0
	for body in bodies:
		if reuse and body.sleeping and frame[i + _SLEEP] > 0.5:
			i += STRIDE
			continue
		var t := body.global_transform
		var q := t.basis.get_rotation_quaternion()
		var v := body.linear_velocity
		var w := body.angular_velocity
		frame[i] = t.origin.x
		frame[i + 1] = t.origin.y
		frame[i + 2] = t.origin.z
		frame[i + 3] = q.x
		frame[i + 4] = q.y
		frame[i + 5] = q.z
		frame[i + 6] = q.w
		frame[i + 7] = v.x
		frame[i + 8] = v.y
		frame[i + 9] = v.z
		frame[i + 10] = w.x
		frame[i + 11] = w.y
		frame[i + 12] = w.z
		frame[i + 13] = 1.0 if body.sleeping else 0.0
		i += STRIDE
	return frame


## Appends a frame, dropping the oldest one when full.
func push(frame: PackedFloat32Array) -> void:
	frames.append(frame)
	while frames.size() > max_frames:
		frames.pop_front()
		first_tick += 1
	while not events.is_empty() and events[0].tick < first_tick:
		events.pop_front()


## Number of bodies awake in a frame.
static func awake_count(frame: PackedFloat32Array) -> int:
	var count := 0
	for i in range(_SLEEP, frame.size(), STRIDE):
		if frame[i] < 0.5:
			count += 1
	return count


## Keeps frames up to and including `tick`; drops later frames and any events at or after `tick`.
func truncate_after(tick: int) -> void:
	var keep := clampi(tick - first_tick + 1, 1, frames.size())
	frames.resize(keep)
	while not events.is_empty() and events.back().tick >= first_tick + keep - 1:
		events.pop_back()


## Starts over with a single frame.
func reset(frame: PackedFloat32Array) -> void:
	frames = [frame]
	first_tick = 0
	events.clear()


func add_event(event: Dictionary) -> void:
	events.append(event)


## Restores every body to a frame, including velocities and sleep state, so the
## simulation can continue from it.
func restore(frame: PackedFloat32Array) -> void:
	var i := 0
	for body in bodies:
		body.global_transform = _transform_at(frame, i)
		body.linear_velocity = Vector3(frame[i + 7], frame[i + 8], frame[i + 9])
		body.angular_velocity = Vector3(frame[i + 10], frame[i + 11], frame[i + 12])
		body.sleeping = frame[i + 13] > 0.5
		i += STRIDE


## Poses every body at a fractional tick between two recorded frames. Only
## transforms are written; use with the physics server inactive.
func pose_at(tick: float) -> void:
	var last := frames.size() - 1
	var position := clampf(tick - first_tick, 0.0, last)
	var index := mini(int(position), last)
	var alpha := position - index
	var a := frames[index]
	if alpha < 1e-4 or index == last:
		_pose_exact(a)
		return
	var b := frames[index + 1]
	var h := tick_seconds
	var t2 := alpha * alpha
	var t3 := t2 * alpha
	var h00 := 2.0 * t3 - 3.0 * t2 + 1.0
	var h10 := (t3 - 2.0 * t2 + alpha) * h
	var h01 := -2.0 * t3 + 3.0 * t2
	var h11 := (t3 - t2) * h
	var i := 0
	for body in bodies:
		if a[i + _SLEEP] > 0.5 and b[i + _SLEEP] > 0.5:
			body.global_transform = _transform_at(a, i)
			i += STRIDE
			continue
		var p0 := Vector3(a[i], a[i + 1], a[i + 2])
		var p1 := Vector3(b[i], b[i + 1], b[i + 2])
		var v0 := Vector3(a[i + 7], a[i + 8], a[i + 9])
		var v1 := Vector3(b[i + 7], b[i + 8], b[i + 9])
		var p: Vector3
		if (v1 - v0).length_squared() < HERMITE_MAX_DV * HERMITE_MAX_DV:
			p = p0 * h00 + v0 * h10 + p1 * h01 + v1 * h11
		else:
			p = p0.lerp(p1, alpha)
		var q0 := Quaternion(a[i + 3], a[i + 4], a[i + 5], a[i + 6])
		var q1 := Quaternion(b[i + 3], b[i + 4], b[i + 5], b[i + 6])
		body.global_transform = Transform3D(Basis(q0.slerp(q1, alpha)), p)
		i += STRIDE


func _pose_exact(frame: PackedFloat32Array) -> void:
	var i := 0
	for body in bodies:
		body.global_transform = _transform_at(frame, i)
		i += STRIDE


static func _transform_at(frame: PackedFloat32Array, i: int) -> Transform3D:
	var q := Quaternion(frame[i + 3], frame[i + 4], frame[i + 5], frame[i + 6]).normalized()
	return Transform3D(Basis(q), Vector3(frame[i], frame[i + 1], frame[i + 2]))
