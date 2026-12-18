class_name ReplayUI
extends CanvasLayer
## On-screen controls: timeline scrubber, transport buttons, replay speed,
## blast settings and status. Keyboard shortcuts are handled here too.

const SPEEDS := [0.1, 0.25, 0.5, 1.0, 2.0]
const DEFAULT_SPEED_INDEX := 3

@onready var _status: Label = %Status
@onready var _settling: Label = %Settling
@onready var _timeline: HSlider = %Timeline
@onready var _time: Label = %Time
@onready var _start: TransportButton = %Start
@onready var _step_back: TransportButton = %StepBack
@onready var _reverse: TransportButton = %Reverse
@onready var _play: TransportButton = %Play
@onready var _step_forward: TransportButton = %StepForward
@onready var _end: TransportButton = %End
@onready var _speed: OptionButton = %Speed
@onready var _loop: CheckBox = %Loop
@onready var _resume: Button = %Resume
@onready var _reset: Button = %Reset
@onready var _strength: HSlider = %Strength
@onready var _strength_value: Label = %StrengthValue
@onready var _radius: HSlider = %Radius
@onready var _radius_value: Label = %RadiusValue
@onready var _stats: Label = %Stats

var _main: Main
## True while the timeline is updated from code, so its value_changed is not taken as a scrub.
var _syncing_timeline := false


## Connects the controls to the scene controller.
func bind(main: Main) -> void:
	_main = main
	for i in SPEEDS.size():
		_speed.add_item("%s×" % _format_speed(SPEEDS[i]), i)
	_speed.select(DEFAULT_SPEED_INDEX)
	_main.set_speed(SPEEDS[DEFAULT_SPEED_INDEX])
	_speed.item_selected.connect(func(index: int) -> void: _main.set_speed(SPEEDS[index]))
	_loop.toggled.connect(_main.set_loop)
	_start.pressed.connect(_main.jump_to_start)
	_step_back.pressed.connect(_main.step.bind(-1))
	_reverse.pressed.connect(_on_reverse)
	_play.pressed.connect(_main.toggle_play)
	_step_forward.pressed.connect(_main.step.bind(1))
	_end.pressed.connect(_main.jump_to_end)
	_resume.pressed.connect(_main.resume)
	_reset.pressed.connect(_main.reset_scene)
	_timeline.value_changed.connect(_on_timeline_changed)
	_strength.value = _main.blast_strength
	_radius.value = _main.blast_radius
	_strength.value_changed.connect(func(v: float) -> void: _main.blast_strength = v)
	_radius.value_changed.connect(func(v: float) -> void: _main.blast_radius = v)


func _process(_delta: float) -> void:
	if _main == null or _main.recorder == null:
		return
	var dt := _main.recorder.tick_seconds
	var first := _main.first_tick()
	var last := _main.last_tick()
	var now := _main.current_tick()
	var span := maxf(float(last - first), 0.0)
	_syncing_timeline = true
	_timeline.max_value = maxf(span * dt, 0.001)
	_timeline.set_value_no_signal((now - first) * dt)
	_syncing_timeline = false
	_time.text = "%5.2f / %5.2f s" % [now * dt, last * dt]

	var mode := _main.mode
	var can_replay := _main.can_replay()
	_timeline.editable = can_replay
	for button: Button in [_start, _step_back, _reverse, _step_forward, _end]:
		button.disabled = not can_replay
	_play.disabled = not can_replay
	_play.glyph = TransportButton.Glyph.PAUSE if (_main.is_playing() or mode == Main.Mode.LIVE) \
			else TransportButton.Glyph.PLAY
	_resume.disabled = mode != Main.Mode.REPLAY
	_reset.disabled = mode == Main.Mode.SETTLING or (mode == Main.Mode.READY and not can_replay)
	_settling.visible = mode == Main.Mode.SETTLING
	_strength_value.text = "%.1f m/s" % _strength.value
	_radius_value.text = "%.2f m" % _radius.value
	# TIME_PHYSICS_PROCESS is the slowest physics iteration of the last second,
	# including the physics server step.
	_stats.text = "%d bodies  ·  physics %.1f ms  ·  %d fps  ·  rec %.1f MB" % [
			_main.recorder.bodies.size(),
			Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
			Engine.get_frames_per_second(),
			_main.recorder.frame_count() * _main.recorder.bodies.size() * SimRecorder.STRIDE * 4 / 1048576.0]
	_update_status(mode)


func _update_status(mode: Main.Mode) -> void:
	match mode:
		Main.Mode.SETTLING:
			_set_status("SETTLING", Color(0.95, 0.8, 0.4))
		Main.Mode.READY:
			_set_status("READY  ·  click the crate", Color(0.55, 0.9, 0.6))
		Main.Mode.LIVE:
			if _main.is_at_rest():
				_set_status("LIVE  ·  at rest", Color(0.95, 0.6, 0.55))
			else:
				_set_status("REC  ·  live", Color(1.0, 0.35, 0.3))
		Main.Mode.REPLAY:
			var rate := _main.play_rate
			if rate == 0.0:
				_set_status("REPLAY  ·  paused", Color(0.5, 0.75, 1.0))
			else:
				var direction := "forward" if rate > 0.0 else "reverse"
				_set_status("REPLAY  ·  %s %s×" % [direction, _format_speed(absf(rate))], Color(0.5, 0.75, 1.0))


func _set_status(text: String, color: Color) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", color)


func _on_reverse() -> void:
	if _main.is_playing() and _main.play_rate < 0.0:
		_main.pause()
	else:
		_main.play(-1.0)


func _on_timeline_changed(value: float) -> void:
	if _syncing_timeline:
		return
	_main.seek(_main.first_tick() + value / _main.recorder.tick_seconds)


func _unhandled_input(event: InputEvent) -> void:
	if _main == null or not (event is InputEventKey) or not event.pressed:
		return
	var handled := true
	match event.keycode:
		KEY_SPACE:
			if not event.echo:
				_main.toggle_play()
		KEY_LEFT:
			_main.step(-1)
		KEY_RIGHT:
			_main.step(1)
		KEY_HOME:
			_main.jump_to_start()
		KEY_END:
			_main.jump_to_end()
		KEY_ENTER, KEY_KP_ENTER:
			_main.resume()
		KEY_R:
			if not event.echo:
				_main.reset_scene()
		_:
			handled = false
	if handled:
		get_viewport().set_input_as_handled()


static func _format_speed(value: float) -> String:
	return ("%.2f" % value).rstrip("0").rstrip(".")
