extends RefCounted

const SECTIONS := [
	["factory", "building", "goods"],
	["district", "district", "energy"],
	["city", "city", "population"],
	["planet", "planet", "science"],
	["orbit", "system", ""],
	["star", "galaxy", ""],
]

static func open(host: Node, on_continue := Callable()) -> ModalPopup:
	var popup := ModalPopup.open(host, Narrative.ui("manual.title"), "library", "", 252)
	popup.dismissable = not on_continue.is_valid()
	popup.cancel_button().hide()
	var diagram := HBoxContainer.new()
	diagram.add_theme_constant_override("separation", 8)
	diagram.alignment = BoxContainer.ALIGNMENT_CENTER
	for section: Array in SECTIONS:
		_add_step(diagram, _section(String(section[0]), String(section[1]), String(section[2])))
	_add_step(diagram, _caption("...", 20))
	_add_step(diagram, _caption(Narrative.ui("manual.endgame").to_upper(), 14))
	popup.add_content(diagram)
	var next := Label.new()
	next.text = Narrative.ui("manual.future")
	next.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	next.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	next.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	popup.add_content(next)
	var confirm := popup.confirm_button()
	confirm.label_text = Narrative.ui("button.continue" if on_continue.is_valid() else "button.close")
	confirm.pressed.connect(func() -> void:
		AudioManager.play("ui_click")
		popup.close()
		if on_continue.is_valid():
			on_continue.call())
	return popup

static func _add_step(diagram: HBoxContainer, step: Control) -> void:
	if diagram.get_child_count() > 0:
		diagram.add_child(_caption(">", 20))
	diagram.add_child(step)

static func _caption(value: String, size: int) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", UIStyle.color(&"text_subtle"))
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return label

static func _section(icon_name: String, id: String, resource: String) -> Control:
	var locked := resource.is_empty()
	var tile := PanelContainer.new()
	tile.theme_type_variation = &"PopupCard"
	tile.custom_minimum_size.x = 132.0
	if locked:
		tile.modulate.a = 0.55
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	tile.add_child(body)
	var tint := UIStyle.color(&"text_subtle") if locked else Economy.color_of(resource)
	var icon := TextureRect.new()
	icon.texture = UIIcons.get_icon(icon_name)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(26, 26)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	icon.modulate = tint
	body.add_child(icon)
	var title := Label.new()
	title.text = Narrative.ui("manual." + id).to_upper()
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", tint)
	body.add_child(title)
	var summary := Label.new()
	summary.text = Narrative.ui("manual.locked") if locked else Narrative.ui("manual." + id + ".body")
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	summary.add_theme_font_size_override("font_size", 12)
	body.add_child(summary)
	return tile
