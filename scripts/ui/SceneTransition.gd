extends CanvasLayer

const BASE_LAYER := 128
const HANDOVER_LAYER := 310

var pending_data:   Variant = null
var _overlay:       ColorRect
var _transitioning: bool = false

func _ready() -> void:
	layer  = BASE_LAYER
	_overlay                  = ColorRect.new()
	_overlay.color            = Color(0, 0, 0, 1)   # start fully black
	_overlay.anchor_right     = 1.0
	_overlay.anchor_bottom    = 1.0
	_overlay.grow_horizontal  = Control.GROW_DIRECTION_BOTH
	_overlay.grow_vertical    = Control.GROW_DIRECTION_BOTH
	_overlay.mouse_filter     = Control.MOUSE_FILTER_STOP
	add_child(_overlay)
	_fade_to_clear()           # reveal the first scene

func _fade_to_clear() -> void:
	var tw := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(_overlay, "color:a", 0.0, 0.40)
	tw.tween_callback(func() -> void:
		if not _transitioning:
			_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
			layer = BASE_LAYER)

func is_fading() -> bool:
	return _overlay != null and _overlay.mouse_filter == Control.MOUSE_FILTER_STOP

func go(path: String, data: Variant = null, cover_interface := false) -> void:
	if _transitioning:
		return
	_transitioning             = true
	pending_data               = data
	layer = HANDOVER_LAYER if cover_interface else BASE_LAYER
	_overlay.mouse_filter      = Control.MOUSE_FILTER_STOP
	var tw := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(_overlay, "color:a", 1.0, 0.35)
	tw.tween_callback(func() -> void:
		get_tree().change_scene_to_file(path)
		_transitioning = false
		_fade_to_clear()         # reveal the new scene
	)
