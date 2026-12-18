extends SceneTree
## Headless checks for recording, replay, rewind and resume.
##
## Run from the project folder:
##   godot --headless --fixed-fps 60 --path . -s res://tests/run_tests.gd
## Exits with code 0 when every check passes, 1 otherwise.

var _failures := 0
var _checks := 0
var main: Main


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	await _test_starts_ready_and_static()
	await _test_live_recording()
	await _test_replay_poses_recorded_frames()
	await _test_resume_continues_from_frame()
	await _test_records_until_rest()
	await _test_reset()
	_test_ring_buffer()
	_test_skeleton_follows_segments()
	print("\n%d checks, %d failed" % [_checks, _failures])
	quit(1 if _failures > 0 else 0)


func _test_starts_ready_and_static() -> void:
	_check(main.mode == Main.Mode.READY, "starts in READY from the baked layout")
	_check(main.recorder.frame_count() == 1, "recording holds only the initial frame")
	var before := main.recorder.capture()
	await _physics_ticks(30)
	_check(_max_position_delta(before, main.recorder.capture()) < 1e-6, "nothing moves while READY")


func _test_live_recording() -> void:
	main.blast(Vector3(0.05, 0.1, 0.0))
	_check(main.mode == Main.Mode.LIVE, "a blast switches to LIVE")
	_check(main.recorder.events.size() == 1 and main.recorder.events[0].tick == 0, "the blast is recorded at tick 0")
	await _physics_ticks(2)
	var count := main.recorder.frame_count()
	await _physics_ticks(40)
	_check(main.recorder.frame_count() == count + 40,
			"one frame per physics tick (%d frames over 40 ticks)" % (main.recorder.frame_count() - count))
	await _physics_ticks(20)
	var moved := _max_position_delta(main.recorder.frames[0], main.recorder.frames.back())
	_check(moved > 0.05, "the blast moved bodies (max %.3f m)" % moved)


func _test_replay_poses_recorded_frames() -> void:
	main.pause()
	_check(main.mode == Main.Mode.REPLAY, "pause switches to REPLAY")
	main.seek(25)
	var frame := main.recorder.frame_at_tick(25)
	_check(_max_position_delta(frame, main.recorder.capture()) < 1e-5, "seek poses bodies exactly at the recorded frame")
	_check(_max_rotation_delta(frame, main.recorder.capture()) < 1e-3, "seek restores recorded rotations")
	await _physics_ticks(20)
	_check(_max_position_delta(frame, main.recorder.capture()) < 1e-5, "physics stays paused during replay")

	main.seek(25.5)
	var a := main.recorder.frame_at_tick(25)
	var b := main.recorder.frame_at_tick(26)
	var mid := main.recorder.capture()
	var worst := 0.0
	for i in range(0, a.size(), SimRecorder.STRIDE):
		var pa := Vector3(a[i], a[i + 1], a[i + 2])
		var pb := Vector3(b[i], b[i + 1], b[i + 2])
		var pm := Vector3(mid[i], mid[i + 1], mid[i + 2])
		worst = maxf(worst, pm.distance_to((pa + pb) * 0.5) - pa.distance_to(pb) * 0.5)
	_check(worst < 0.002, "a half-tick seek lies between the two frames (excess %.4f m)" % worst)

	main.step(1)
	_check(is_equal_approx(main.playhead, 27.0), "step advances one tick from the rounded playhead")
	main.jump_to_start()
	_check(main.playhead == main.recorder.first_tick, "jump to start")
	main.play(1.0)
	await _process_frames(30)
	_check(main.playhead > main.recorder.first_tick, "forward playback advances the playhead")
	main.play(-1.0)
	var at := main.playhead
	await _process_frames(10)
	_check(main.playhead < at, "reverse playback moves the playhead back")
	main.pause()


func _test_resume_continues_from_frame() -> void:
	var original := main.recorder.frames.duplicate()
	var events_before := main.recorder.events.size()
	main.seek(20)
	main.resume()
	_check(main.mode == Main.Mode.LIVE, "resume switches to LIVE")
	var restored := main.recorder.capture()
	var pose_error := _max_position_delta(original[20], restored)
	var velocity_error := 0.0
	for i in restored.size():
		if i % SimRecorder.STRIDE >= 7:
			velocity_error = maxf(velocity_error, absf(restored[i] - original[20][i]))
	_check(pose_error < 1e-6 and velocity_error == 0.0,
			"resume restores the recorded state (pose %.7f m, velocity %.7f m/s)" % [pose_error, velocity_error])
	_check(main.recorder.last_tick() == 20, "resume discards frames after the playhead")
	var limit := 30
	while main.recorder.last_tick() < 30 and limit > 0:
		await physics_frame
		limit -= 1
	_check(main.recorder.last_tick() == 30, "recording continues from the resumed tick (last %d)" % main.recorder.last_tick())
	# The contact solver's warm-start state is not exposed, so a resumed run
	# drifts from the original; most bodies must still follow it closely.
	var first := _position_deltas(original[21], main.recorder.frame_at_tick(21))
	var tenth := _position_deltas(original[30], main.recorder.frame_at_tick(30))
	var motion := _position_deltas(original[20], original[21])
	print("  resume divergence: tick +1 p95 %.5f max %.5f m (recorded motion p95 %.5f m), tick +10 median %.5f max %.5f m"
			% [_percentile(first, 0.95), first[-1], _percentile(motion, 0.95), _percentile(tenth, 0.5), tenth[-1]])
	_check(_percentile(first, 0.95) < 0.005, "one tick after resume, 95% of bodies are within 5 mm of the recording")
	_check(_percentile(tenth, 0.5) < 0.005, "ten ticks after resume, the median body is within 5 mm of the recording")
	_check(main.recorder.events.size() == events_before, "events before the resume point are kept")

	main.pause()
	main.seek(10)
	main.blast(Vector3(-0.2, 0.1, 0.1))
	_check(main.recorder.last_tick() == 10, "blasting during replay branches at the playhead")
	_check(main.recorder.events.size() == 2 and main.recorder.events[1].tick == 10, "the branch keeps the old blast and adds the new one")


func _test_records_until_rest() -> void:
	var limit := 60 * 20
	while not main.is_at_rest() and limit > 0:
		await physics_frame
		limit -= 1
	_check(main.is_at_rest(), "everything comes to rest within 20 s")
	var count := main.recorder.frame_count()
	await _physics_ticks(30)
	_check(main.recorder.frame_count() == count, "recording pauses while everything is at rest")
	print("  recorded %.2f s until rest" % (main.recorder.last_tick() * main.recorder.tick_seconds))


func _test_reset() -> void:
	main.reset_scene()
	_check(main.mode == Main.Mode.READY, "reset returns to READY")
	_check(main.recorder.frame_count() == 1 and main.recorder.events.is_empty(), "reset clears the recording")
	var initial := main.recorder.frames[0]
	_check(_max_position_delta(initial, main.recorder.capture()) < 1e-5, "reset restores the initial layout")
	await _physics_ticks(10)
	_check(_max_position_delta(initial, main.recorder.capture()) < 1e-6, "still static after reset")


func _test_ring_buffer() -> void:
	var bodies: Array[RigidBody3D] = [main.crate]
	var rec := SimRecorder.new(bodies, 0.1, 0.5) # 6 frames
	rec.reset(rec.capture())
	rec.add_event({"tick": 0})
	for i in 10:
		rec.push(rec.capture())
	_check(rec.frame_count() == 6, "ring buffer keeps max_seconds of frames")
	_check(rec.first_tick == 5 and rec.last_tick() == 10, "ring buffer advances first_tick")
	_check(rec.events.is_empty(), "events older than the buffer are dropped")


func _test_skeleton_follows_segments() -> void:
	main.seek(0)
	var fish: MulletRagdoll = main.contents.fish[0]
	fish.sync_skeleton()
	var skeleton := fish.skeleton
	var worst := 0.0
	for k in fish.segments.size():
		var bone := skeleton.find_bone(fish.segment_bones[k])
		var bone_world := skeleton.global_transform * skeleton.get_bone_global_pose(bone)
		worst = maxf(worst, bone_world.origin.distance_to(fish.segments[k].global_position))
	_check(worst < 1e-4, "skeleton bones follow the segment bodies (max %.6f m)" % worst)


# --- Helpers -----------------------------------------------------------------------

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if condition:
		print("  ok    ", label)
	else:
		_failures += 1
		print("  FAIL  ", label)


func _physics_ticks(count: int) -> void:
	for i in count:
		await physics_frame


func _process_frames(count: int) -> void:
	for i in count:
		await process_frame


static func _max_position_delta(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var worst := 0.0
	for i in range(0, mini(a.size(), b.size()), SimRecorder.STRIDE):
		worst = maxf(worst, Vector3(a[i], a[i + 1], a[i + 2]).distance_to(Vector3(b[i], b[i + 1], b[i + 2])))
	return worst


## Sorted per-body position differences between two frames.
static func _position_deltas(a: PackedFloat32Array, b: PackedFloat32Array) -> PackedFloat32Array:
	var deltas := PackedFloat32Array()
	for i in range(0, mini(a.size(), b.size()), SimRecorder.STRIDE):
		deltas.append(Vector3(a[i], a[i + 1], a[i + 2]).distance_to(Vector3(b[i], b[i + 1], b[i + 2])))
	deltas.sort()
	return deltas


static func _percentile(sorted: PackedFloat32Array, p: float) -> float:
	return sorted[clampi(int(ceil(p * sorted.size())) - 1, 0, sorted.size() - 1)]


static func _max_rotation_delta(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var worst := 0.0
	for i in range(0, mini(a.size(), b.size()), SimRecorder.STRIDE):
		var qa := Quaternion(a[i + 3], a[i + 4], a[i + 5], a[i + 6])
		var qb := Quaternion(b[i + 3], b[i + 4], b[i + 5], b[i + 6])
		worst = maxf(worst, qa.angle_to(qb))
	return worst
