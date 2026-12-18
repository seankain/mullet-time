class_name OrbitCamera
extends Node3D
## Orbits a Camera3D around this node's position.
##
## Drag with the left or right mouse button to orbit, use the wheel (or a
## pinch gesture) to zoom. A left click that does not drag emits `clicked`.

signal clicked(screen_position: Vector2)

@export var distance := 1.6
@export var min_distance := 0.6
@export var max_distance := 5.0
@export_range(-89.0, 0.0) var pitch_degrees := -50.0
@export_range(-89.0, 0.0) var min_pitch_degrees := -85.0
@export_range(-89.0, 0.0) var max_pitch_degrees := -5.0
@export var yaw_degrees := 30.0
## Degrees per pixel of drag.
@export var orbit_sensitivity := 0.3
## A press that moves less than this (in pixels) before release counts as a click.
@export var click_tolerance := 6.0
## Higher is snappier.
@export var smoothing := 14.0

@onready var camera: Camera3D = $Camera3D

var _target_yaw := 0.0
var _target_pitch := 0.0
var _target_distance := 0.0
var _press_position := Vector2.ZERO
var _dragging := false
var _pressed_button := MOUSE_BUTTON_NONE


func _ready() -> void:
	_target_yaw = yaw_degrees
	_target_pitch = pitch_degrees
	_target_distance = distance
	_apply()


func _process(delta: float) -> void:
	var k := 1.0 - exp(-smoothing * delta)
	yaw_degrees = lerpf(yaw_degrees, _target_yaw, k)
	pitch_degrees = lerpf(pitch_degrees, _target_pitch, k)
	distance = lerpf(distance, _target_distance, k)
	_apply()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		_on_mouse_button(event)
	elif event is InputEventMouseMotion and _pressed_button != MOUSE_BUTTON_NONE:
		if not _dragging and event.position.distance_to(_press_position) > click_tolerance:
			_dragging = true
		if _dragging:
			_target_yaw -= event.relative.x * orbit_sensitivity
			_target_pitch = clampf(_target_pitch - event.relative.y * orbit_sensitivity,
					min_pitch_degrees, max_pitch_degrees)
			get_viewport().set_input_as_handled()
	elif event is InputEventMagnifyGesture:
		_zoom(1.0 / event.factor)
	elif event is InputEventPanGesture:
		_target_yaw -= event.delta.x * orbit_sensitivity * 4.0
		_target_pitch = clampf(_target_pitch - event.delta.y * orbit_sensitivity * 4.0,
				min_pitch_degrees, max_pitch_degrees)


func _on_mouse_button(event: InputEventMouseButton) -> void:
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP:
			if event.pressed:
				_zoom(0.9)
		MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed:
				_zoom(1.0 / 0.9)
		MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT:
			if event.pressed and _pressed_button == MOUSE_BUTTON_NONE:
				_pressed_button = event.button_index
				_press_position = event.position
				_dragging = false
			elif not event.pressed and event.button_index == _pressed_button:
				var was_click := not _dragging and event.button_index == MOUSE_BUTTON_LEFT
				_pressed_button = MOUSE_BUTTON_NONE
				_dragging = false
				if was_click:
					clicked.emit(event.position)
			get_viewport().set_input_as_handled()


func _zoom(factor: float) -> void:
	_target_distance = clampf(_target_distance * factor, min_distance, max_distance)


func _apply() -> void:
	rotation_degrees = Vector3(pitch_degrees, yaw_degrees, 0.0)
	camera.position = Vector3(0.0, 0.0, distance)
