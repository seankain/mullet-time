class_name CrateLayout
extends Resource
## A settled arrangement of the crate's contents, saved so the scene can start
## at rest without simulating the settling on every load.
##
## Regenerate with:  godot --headless --fixed-fps 60 --path . -- --bake-layout

## Describes the spawn settings this layout was made from; a mismatch means it is stale.
@export var signature := ""
## One SimRecorder frame.
@export var state := PackedFloat32Array()
