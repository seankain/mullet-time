class_name Main
extends Node3D
## Runs the crate scene.
##
## Modes:
## - SETTLING: the contents fall into place under live physics (only when no
##   baked layout matches the current spawn settings).
## - READY:    everything rests in its initial arrangement; physics is paused.
## - LIVE:     physics runs and every tick is recorded.
## - REPLAY:   physics is paused and bodies are posed from the recording at the
##             playhead, which can play forwards or backwards, step or scrub.
##
## Clicking the scene applies a blast. From READY or REPLAY that first restores
## the recorded frame under the playhead (positions, velocities, sleep state),
## discards the recording after it and continues live from there.

signal mode_changed(mode: Mode)

enum Mode { SETTLING, READY, LIVE, REPLAY }

const LAYOUT_PATH := "res://data/crate_layout.res"
const LAYOUT_VERSION := 1
## Pass after "--" on the command line to re-settle and save the layout, then quit.
const BAKE_ARG := "--bake-layout"

@export_group("Blast")
## Speed given to a light object (blast_reference_mass) at the blast centre.
@export_range(0.5, 15.0, 0.1, "suffix:m/s") var blast_strength := 6.0
@export_range(0.05, 1.0, 0.01, "suffix:m") var blast_radius := 0.35
## The blast is centred this far beyond the clicked surface, inside the pile,
## so that what was clicked is thrown up and out rather than pushed down.
@export_range(0.0, 0.3, 0.01, "suffix:m") var blast_depth := 0.06
## Upward bias of the blast direction; 0 is purely radial.
@export_range(0.0, 2.0) var blast_lift := 0.8
## Heavier bodies receive less speed: speed scales with (reference_mass / mass)^blast_mass_exponent.
@export var blast_reference_mass := 0.1
@export_range(0.0, 1.0) var blast_mass_exponent := 0.35
## Random spin added at the blast centre, in rad/s.
@export var blast_spin := 8.0
@export_group("Recording")
## Older frames are discarded beyond this length.
@export var max_record_seconds := 40.0
## Simulated time allowed for the contents to settle when no baked layout matches.
@export var settle_seconds := 5.0

@onready var crate: RigidBody3D = $Crate
@onready var contents: CrateContents = $Contents
@onready var camera_rig: OrbitCamera = $CameraRig
@onready var blast_fx: BlastFx = $BlastFx
@onready var ui: ReplayUI = $UI

var mode := Mode.SETTLING
var recorder: SimRecorder
## Fractional tick shown in REPLAY.
var playhead := 0.0
## Ticks advanced per tick of real time while replaying; negative plays backwards.
var play_rate := 0.0
## Replay speed chosen in the UI (always positive).
var speed := 1.0
var loop := false

var _initial_state := PackedFloat32Array()
var _body_centers := PackedVector3Array()
var _settle_ticks := 0
var _skip_next_capture := false
var _callback_physics_frame := -1
var _at_rest := true
var _baking := false
var _blast_count := 0


func _ready() -> void:
	process_priority = -10 # Pose bodies before the fish copy them into their skeletons.
	_baking = OS.get_cmdline_user_args().has(BAKE_ARG)
	contents.build()
	var bodies: Array[RigidBody3D] = [crate]
	bodies.append_array(contents.get_bodies())
	_body_centers = PackedVector3Array([Vector3.ZERO])
	_body_centers.append_array(contents.get_body_centers())
	recorder = SimRecorder.new(bodies, 1.0 / Engine.physics_ticks_per_second, max_record_seconds)
	camera_rig.clicked.connect(_on_view_clicked)
	ui.bind(self)
	if not _baking and _load_layout():
		_enter_ready()
	else:
		_begin_settling()


func _physics_process(_delta: float) -> void:
	_callback_physics_frame = Engine.get_physics_frames()
	match mode:
		Mode.SETTLING:
			_settle_ticks += 1
			var min_ticks := Engine.physics_ticks_per_second
			var max_ticks := int(settle_seconds * Engine.physics_ticks_per_second)
			if _settle_ticks >= max_ticks or (_settle_ticks >= min_ticks and _all_asleep()):
				_finish_settling()
		Mode.LIVE:
			_record_tick()


func _process(delta: float) -> void:
	if mode == Mode.REPLAY and play_rate != 0.0:
		playhead += play_rate * delta / recorder.tick_seconds
		var first := float(recorder.first_tick)
		var last := float(recorder.last_tick())
		if playhead > last:
			playhead = first if loop else last
			if not loop:
				play_rate = 0.0
		elif playhead < first:
			playhead = last if loop else first
			if not loop:
				play_rate = 0.0
		recorder.pose_at(playhead)
	blast_fx.show_at(recorder.events, current_tick(), recorder.tick_seconds)


# --- Queries for the UI -------------------------------------------------------

## Tick currently shown on screen.
func current_tick() -> float:
	if mode == Mode.REPLAY:
		return playhead
	return float(recorder.last_tick())


func first_tick() -> int:
	return recorder.first_tick


func last_tick() -> int:
	return recorder.last_tick()


func is_playing() -> bool:
	return mode == Mode.REPLAY and play_rate != 0.0


## True in LIVE once every body has fallen asleep (recording pauses until the next blast).
func is_at_rest() -> bool:
	return _at_rest


func can_replay() -> bool:
	return mode in [Mode.LIVE, Mode.REPLAY] or (mode == Mode.READY and recorder.frame_count() > 1)


# --- Controls -------------------------------------------------------------------

## Play/pause toggle. In LIVE it pauses (switching to REPLAY).
func toggle_play() -> void:
	if is_playing() or mode == Mode.LIVE:
		pause()
	else:
		play(1.0)


## Plays the recording forwards (direction > 0) or backwards (direction < 0).
func play(direction: float) -> void:
	if not _enter_replay():
		return
	var first := float(recorder.first_tick)
	var last := float(recorder.last_tick())
	if direction > 0.0 and playhead >= last - 0.01:
		playhead = first
	elif direction < 0.0 and playhead <= first + 0.01:
		playhead = last
	play_rate = signf(direction) * speed


func pause() -> void:
	if _enter_replay():
		play_rate = 0.0


## Shows the recording at a (fractional) tick and pauses.
func seek(tick: float) -> void:
	if not _enter_replay():
		return
	play_rate = 0.0
	playhead = clampf(tick, recorder.first_tick, recorder.last_tick())
	recorder.pose_at(playhead)


func step(ticks: int) -> void:
	if _enter_replay():
		seek(roundf(playhead) + ticks)


func jump_to_start() -> void:
	seek(recorder.first_tick)


func jump_to_end() -> void:
	seek(recorder.last_tick())


func set_speed(value: float) -> void:
	speed = value
	if play_rate != 0.0:
		play_rate = signf(play_rate) * speed


func set_loop(value: bool) -> void:
	loop = value


## Continues the simulation from the frame under the playhead, discarding later frames.
func resume() -> void:
	if mode == Mode.REPLAY:
		_go_live()


## Back to the initial arrangement with an empty recording.
func reset_scene() -> void:
	if mode != Mode.SETTLING:
		_enter_ready()


## Applies a blast centred at a world position.
func blast(center: Vector3) -> void:
	if mode == Mode.SETTLING:
		return
	_go_live()
	recorder.add_event({"tick": recorder.last_tick(), "position": center, "radius": blast_radius})
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([recorder.last_tick(), _blast_count])
	_blast_count += 1
	var hit_any := false
	for i in recorder.bodies.size():
		var body := recorder.bodies[i]
		var offset := body.global_transform * _body_centers[i] - center
		var distance := offset.length()
		if distance >= blast_radius:
			continue
		var falloff := 1.0 - distance / blast_radius
		var direction := offset / distance if distance > 1e-4 else Vector3.UP
		direction = (direction + Vector3.UP * blast_lift).normalized()
		var speed_gain := minf(pow(blast_reference_mass / body.mass, blast_mass_exponent), 1.5)
		body.sleeping = false
		body.apply_central_impulse(direction * body.mass * blast_strength * speed_gain * falloff)
		var axis := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1))
		body.angular_velocity += axis.normalized() * blast_spin * speed_gain * falloff
		hit_any = true
	if hit_any:
		_at_rest = false


# --- Internals ------------------------------------------------------------------

func _on_view_clicked(screen_position: Vector2) -> void:
	var camera := camera_rig.camera
	var from := camera.project_ray_origin(screen_position)
	var to := from + camera.project_ray_normal(screen_position) * 100.0
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to))
	if not hit.is_empty():
		blast(hit.position + camera.project_ray_normal(screen_position) * blast_depth)


func _set_mode(value: Mode) -> void:
	mode = value
	mode_changed.emit(mode)


func _record_tick() -> void:
	if _skip_next_capture:
		# No physics step has run since the state was restored.
		_skip_next_capture = false
		return
	if _at_rest:
		return
	var frame := recorder.capture(recorder.frames.back())
	recorder.push(frame)
	if SimRecorder.awake_count(frame) == 0:
		_at_rest = true


## Switches to REPLAY, showing the latest frame. Returns false if there is nothing to replay.
func _enter_replay() -> bool:
	if mode == Mode.REPLAY:
		return true
	if not can_replay():
		return false
	PhysicsServer3D.set_active(false)
	play_rate = 0.0
	playhead = recorder.last_tick()
	recorder.pose_at(playhead)
	_set_mode(Mode.REPLAY)
	return true


## Switches to LIVE, continuing from the frame under the playhead.
func _go_live() -> void:
	if mode == Mode.LIVE:
		return
	var tick := recorder.last_tick()
	if mode == Mode.REPLAY:
		tick = int(roundf(playhead))
	recorder.truncate_after(tick)
	var frame: PackedFloat32Array = recorder.frames.back()
	recorder.restore(frame)
	PhysicsServer3D.set_active(true)
	# The next capture must follow a physics step. A restore made after this
	# node's callback in the current physics iteration is stepped before the
	# next callback; a restore made anywhere else (input, idle frame) is not.
	_skip_next_capture = not (Engine.is_in_physics_frame()
			and _callback_physics_frame == Engine.get_physics_frames())
	_at_rest = SimRecorder.awake_count(frame) == 0
	play_rate = 0.0
	_set_mode(Mode.LIVE)


func _enter_ready() -> void:
	recorder.reset(_initial_state)
	recorder.restore(_initial_state)
	PhysicsServer3D.set_active(false)
	play_rate = 0.0
	playhead = 0.0
	_at_rest = true
	_set_mode(Mode.READY)


func _begin_settling() -> void:
	_settle_ticks = 0
	PhysicsServer3D.set_active(true)
	_set_mode(Mode.SETTLING)


func _finish_settling() -> void:
	var state := recorder.capture()
	# Start perfectly at rest: no velocity, everything asleep.
	for i in range(0, state.size(), SimRecorder.STRIDE):
		for j in range(7, 13):
			state[i + j] = 0.0
		state[i + 13] = 1.0
	_initial_state = state
	if _baking:
		_save_layout()
		get_tree().quit()
		return
	_enter_ready()


func _all_asleep() -> bool:
	for body in recorder.bodies:
		if not body.sleeping:
			return false
	return true


func _layout_signature() -> String:
	return "v%d | %d bodies | %s" % [LAYOUT_VERSION, recorder.bodies.size(), contents.describe()]


func _load_layout() -> bool:
	if not ResourceLoader.exists(LAYOUT_PATH):
		return false
	var layout := load(LAYOUT_PATH) as CrateLayout
	if layout == null or layout.signature != _layout_signature() \
			or layout.state.size() != recorder.bodies.size() * SimRecorder.STRIDE:
		push_warning("Baked crate layout does not match the scene; settling at startup instead. " +
				"Re-bake with: godot --headless --fixed-fps 60 --path . -- %s" % BAKE_ARG)
		return false
	_initial_state = layout.state
	return true


func _save_layout() -> void:
	var layout := CrateLayout.new()
	layout.signature = _layout_signature()
	layout.state = _initial_state
	DirAccess.make_dir_recursive_absolute(LAYOUT_PATH.get_base_dir())
	var error := ResourceSaver.save(layout, LAYOUT_PATH)
	if error == OK:
		print("Saved settled layout (%d bodies, %d ticks) to %s" % [recorder.bodies.size(), _settle_ticks, LAYOUT_PATH])
	else:
		push_error("Could not save %s: %s" % [LAYOUT_PATH, error_string(error)])
