## SkillTreeView — Graph representation of the Skill/Upgrade Tree.
## Renders and navigates the research graph. Purchases spend Science.
class_name SkillTreeView
extends Control

signal tree_opened
signal tree_closed

static var is_open: bool = false
static var _saved_position: Vector2 = Vector2.ZERO
static var _saved_zoom:     float   = 1.0
## Which civilization's tree is shown (fractal: each tree's centre opens the one before).
static var _view_civ: int = -1

var _font: Font
var _nodes_container: Control
var _connections_draw: Control
var _close_btn: Button

# Keep track of active nodes for drawing connections
var _ui_nodes: Dictionary = {} # id -> PanelContainer

# Drag state variables
var _is_dragging: bool = false
var _drag_offset: Vector2 = Vector2.ZERO
var _center_ctrl: Control
var _bg: ColorRect
# Where input put the canvas; _center_ctrl's position / scale ease toward these
# (_process), and a flung drag keeps sliding a moment after release.
var _pos_t: Vector2 = Vector2.ZERO
var _zoom_t: float = 1.0
var _pan_vel: Vector2 = Vector2.ZERO   # px/s
var _last_pan_usec: int = 0
const CAM_EASE     := 14.0   # 1/s
const PAN_FRICTION := 4.5    # 1/s

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	SkillTreeView.is_open = true
	tree_opened.emit()
	
	# Put it on top of other HUD layers
	z_as_relative = false
	z_index = 200

	# Dark fully opaque fullscreen background with blueprint dots
	_bg = ColorRect.new()
	_bg.color = UIStyle.color(&"panel_bg") # Tam opak (arkayı göstermez)
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	
	# Blueprint Grid Effect (moves with the camera and scales with zoom)
	_bg.draw.connect(func() -> void:
		# depth behind the tree (playtest 07.11 K): a soft glow round the centre
		# and faint orbit rings at the distances its nodes stand at
		var c0: Vector2 = self._center_ctrl.position
		var glow := UIStyle.color(&"accent")
		for k in 10:
			_bg.draw_circle(c0, (900.0 - k * 80.0) * self._zoom, Color(glow, 0.012))
		for r: float in self._ring_radii:
			_bg.draw_arc(c0, r * self._zoom, 0.0, TAU, 96, Color(UIStyle.color(&"accent_dim"), 0.16), 1.0, true)
		var dot_color := Color(UIStyle.color(&"accent_dim"), 0.35)
		var grid_size: int = maxi(10, int(40.0 * self._zoom))
		var dot_size: float = maxf(1.0, 2.0 * self._zoom)
		
		var w := int(_bg.size.x)
		var h := int(_bg.size.y)
		
		var offset_x = int(self._center_ctrl.position.x) % grid_size
		var offset_y = int(self._center_ctrl.position.y) % grid_size
		if offset_x < 0: offset_x += grid_size
		if offset_y < 0: offset_y += grid_size
		
		for x in range(offset_x - grid_size, w + grid_size, grid_size):
			for y in range(offset_y - grid_size, h + grid_size, grid_size):
				_bg.draw_rect(Rect2(x, y, dot_size, dot_size), dot_color)
	)
	
	# Background captures click so we can drag the whole canvas by clicking on empty space
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)

	_font = load("res://theme/fonts/Tomorrow/Tomorrow-Regular.ttf")

	# Graph container centered in screen
	_center_ctrl = Control.new()
	_center_ctrl.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_center_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_center_ctrl)

	# Drawing layer for connecting lines (underneath nodes)
	_connections_draw = Control.new()
	_connections_draw.custom_minimum_size = Vector2(20000, 20000)
	_connections_draw.position = Vector2(-10000, -10000)
	_connections_draw.draw.connect(_draw_connections)
	_connections_draw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center_ctrl.add_child(_connections_draw)

	# Node buttons container
	_nodes_container = Control.new()
	_nodes_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center_ctrl.add_child(_nodes_container)

	# Restore last pan/zoom position from this session
	if _saved_position != Vector2.ZERO or _saved_zoom != 1.0:
		_center_ctrl.position = _saved_position
		_zoom = _saved_zoom
		_center_ctrl.scale = Vector2(_zoom, _zoom)
	_pos_t = _center_ctrl.position
	_zoom_t = _zoom

	# Build all nodes and position them
	if SkillTreeView._view_civ < 0:
		SkillTreeView._view_civ = GameState.civilization_type
	_build_tree_graph()
	_update_ring_radii()
	if SkillTreeView._view_civ == 0 and _saved_position == Vector2.ZERO and _saved_zoom == 1.0:
		_fit_tip_zero()

	# (no title: playtest — the tree speaks for itself)

	# Subtitle
	var sub := Label.new()
	sub.text = "Spend Science to research new technology // double-click a centre node to move between civilizations"
	if _font: sub.add_theme_font_override("font", _font)
	sub.add_theme_font_size_override("font_size", 9)
	sub.add_theme_color_override("font_color", UIStyle.color(&"text_muted"))
	sub.set_anchors_preset(Control.PRESET_CENTER_TOP)
	sub.grow_horizontal = Control.GROW_DIRECTION_BOTH
	sub.offset_top = 48.0
	add_child(sub)

	# Close button at the bottom center
	_close_btn = IconButton.create("CLOSE", "close")
	_close_btn.min_size = Vector2(100, 30)
	_close_btn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_close_btn.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_close_btn.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_close_btn.offset_bottom = -20.0
	
	
	
	_close_btn.pressed.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL)
		SkillTreeView._saved_position = _pos_t
		SkillTreeView._saved_zoom     = _zoom_t
		SkillTreeView.is_open = false
		tree_closed.emit()
		queue_free())
	_close_btn.mouse_entered.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.POINTER))
	_close_btn.mouse_exited.connect(func() -> void:
		CursorManager.set_state(CursorManager.State.NORMAL))
	add_child(_close_btn)
	# IconButton sizes itself (growing right), so centre it on its width
	_close_btn.resized.connect(_centre_close_btn)
	_centre_close_btn.call_deferred()

	# Listen to skill unlocks to redraw connections & button states
	get_node("/root/SkillTree").skill_unlocked.connect(_on_skill_unlocked)

var _title: Label

## Keeps the close button centred horizontally on the screen.
func _centre_close_btn() -> void:
	if _close_btn == null or not is_instance_valid(_close_btn):
		return
	var w := _close_btn.size.x
	_close_btn.anchor_left = 0.5
	_close_btn.anchor_right = 0.5
	_close_btn.offset_left = -w * 0.5
	_close_btn.offset_right = w * 0.5

func _title_text() -> String:
	var t := "✦ CIVILIZATION TYPE %d RESEARCH ✦" % SkillTreeView._view_civ
	if SkillTreeView._view_civ > GameState.playable_content_type:
		t += "  (preview)"
	return t

## Shows another civilization's tree (fractal descent / ascent).
func _show_civ(civ: int) -> void:
	SkillTreeView._view_civ = clampi(civ, 0, 1)
	TooltipManager.hide_tip()
	AudioManager.play("click")
	_center_ctrl.position = get_viewport_rect().size * 0.5
	_pos_t = _center_ctrl.position
	_pan_vel = Vector2.ZERO
	if _title != null:
		_title.text = _title_text()
	_build_tree_graph()
	_update_ring_radii()
	if SkillTreeView._view_civ == 0:
		_fit_tip_zero()
	else:
		_zoom = 1.0
		_zoom_t = _zoom
		_center_ctrl.scale = Vector2.ONE
	_connections_draw.queue_redraw()
	_bg.queue_redraw()
	if _kb_id != "":   # the keys go on from the other tree's centre
		(func() -> void: _kb_light(_kb_start())).call_deferred()

## Every non-retired node in the selected civilization is visible.
func _in_view(st: Node, id: String) -> bool:
	var node = st.get("nodes")[id]
	return int(node.civilization) == SkillTreeView._view_civ and bool(st.call("is_visible", id))

func _fit_tip_zero() -> void:
	var bounds := Rect2()
	for id: String in _ui_nodes:
		var node_position: Vector2 = SkillTree.nodes[id].pos
		bounds = bounds.expand(node_position)
	bounds = bounds.grow(40.0)
	var viewport_size := get_viewport_rect().size
	var available := (viewport_size - Vector2(64.0, 132.0)).max(Vector2.ONE)
	_zoom = clampf(minf(available.x / bounds.size.x, available.y / bounds.size.y), TIP_ZERO_MIN_ZOOM, 1.0)
	_zoom_t = _zoom
	_center_ctrl.scale = Vector2.ONE * _zoom
	_center_ctrl.position = viewport_size * 0.5 - bounds.get_center() * _zoom
	_pos_t = _center_ctrl.position

## Node names show from this zoom up (smaller, they are unreadable specks).
const NAME_MIN_ZOOM := 0.6
const TIP_ZERO_MIN_ZOOM := 0.15
var _name_labels: Array[Label] = []

func _build_tree_graph() -> void:
	for c in _nodes_container.get_children():
		_nodes_container.remove_child(c)
		c.queue_free()
	_ui_nodes.clear()
	_name_labels.clear()

	var st: Node = get_node("/root/SkillTree")
	var tip_zero := SkillTreeView._view_civ == 0
	var course_target := ColonyTutorial.research_for_step(ColonyTutorial.step()) if ColonyTutorial.active() else ""
	for id in st.get("nodes").keys():
		var node = st.get("nodes")[id]
		
		if not _in_view(st, id):
			continue

		var cur_lv: int = st.call("get_skill_level", id)
		var max_lv: int = node.max_level
		var is_max_level := cur_lv >= max_lv
		var unlocked: bool = cur_lv > 0
		var purchasable: bool = st.call("can_purchase", id)

		var card := PanelContainer.new()
		card.mouse_filter = Control.MOUSE_FILTER_PASS
		var shape_type: int = node.get("shape") if "shape" in node else 0
		var card_size := 48.0
		if shape_type == 2:
			card_size = 72.0
		if tip_zero:
			match shape_type:
				SkillTree.NodeShape.CIRCLE: card_size = 62.0 if id == "root" else 44.0
				SkillTree.NodeShape.DIAMOND: card_size = 30.0
				_: card_size = 36.0
			
		card.custom_minimum_size = Vector2(card_size, card_size)
		card.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		card.size_flags_vertical = Control.SIZE_SHRINK_CENTER

		# Style based on status (60-30-10 Theme)
		var bg_color := Color(UIStyle.color(&"item_bg"), 0.92)
		var border_color := Color(UIStyle.color(&"text_muted"), 0.85) # Locked nodes
		var shadow_color := Color(0.0, 0.0, 0.0, 0.0)
		var border_width := 1.0
		
		# owned nodes wear their line's colour (playtest 07.11 K: every owned node
		# was the same green, so the tree read flat)
		var fam: Color = LINE_COLORS.get(String(node.line) if "line" in node else "", Color(0.75, 0.70, 1.0))
		if id == "root":
			fam = Color(0.95, 0.82, 0.40)
		if tip_zero and not unlocked:
			border_color = Color(fam.lerp(UIStyle.color(&"text_muted"), 0.45), 0.85 if id == course_target else 0.44)
			border_width = 2.0
		if is_max_level:
			bg_color = Color(UIStyle.color(&"item_bg").lerp(fam, 0.38), 0.97)
			border_color = fam.lightened(0.3)
			shadow_color = Color(fam, 0.5)
			border_width = 2.5
		elif cur_lv > 0:
			bg_color = Color(UIStyle.color(&"item_bg").lerp(fam, 0.24), 0.96)
			border_color = fam
			shadow_color = Color(fam, 0.32)
			border_width = 2.0
		elif purchasable and not tip_zero:
			bg_color = Color(UIStyle.color(&"item_bg_hover"), 0.95)
			border_color = UIStyle.color(&"accent")
			shadow_color = Color(UIStyle.color(&"accent"), 0.25)
			border_width = 2.0

		if node.act2 if "act2" in node else false:
			bg_color = Color(0.06, 0.05, 0.1, 0.85)
			border_color = Color(0.45, 0.38, 0.7, 0.6)
			border_width = 1.0
		card.add_theme_stylebox_override("panel", StyleBoxEmpty.new())

		# Add a wrapper Control inside the PanelContainer to escape Container alignment rules
		var wrapper := Control.new()
		wrapper.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# Fill the PanelContainer space completely
		wrapper.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		card.add_child(wrapper)

		# Custom Shape Drawing Layer
		var bg_shape := Control.new()
		bg_shape.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bg_shape.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		bg_shape.draw.connect(func() -> void:
			var c := Vector2(card_size * 0.5, card_size * 0.5)
			var r := 22.0
			
			var pts := PackedVector2Array()
			var glow_pts := PackedVector2Array()
			
			if shape_type == 2: # CIRCLE (Large)
				r = card_size * 0.42
				for i in range(13):
					var angle = i * PI * 2.0 / 12.0
					pts.append(c + Vector2(cos(angle), sin(angle)) * r)
					glow_pts.append(c + Vector2(cos(angle), sin(angle)) * (r + 2.0))
			elif shape_type == 1: # DIAMOND (Small)
				r = card_size * 0.36 if tip_zero else 16.0
				for i in range(5):
					var angle = i * PI / 2.0
					pts.append(c + Vector2(cos(angle), sin(angle)) * r)
					glow_pts.append(c + Vector2(cos(angle), sin(angle)) * (r + 2.0))
			elif shape_type == SkillTree.NodeShape.SQUARE:
				r = card_size * 0.34
				for dir: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1), Vector2(-1, -1)]:
					pts.append(c + dir * r)
					glow_pts.append(c + dir * (r + 2.0))
			else: # HEXAGON
				r = card_size * 0.39 if tip_zero else r
				for i in range(7):
					var angle = i * PI / 3.0 + PI / 6.0
					pts.append(c + Vector2(cos(angle), sin(angle)) * r)
					glow_pts.append(c + Vector2(cos(angle), sin(angle)) * (r + 2.0))
			
			# Draw Glow (Shadow)
			if shadow_color.a > 0:
				bg_shape.draw_polyline(glow_pts, shadow_color, 4.0, true)
			
			# Draw Fill & Outline
			bg_shape.draw_colored_polygon(pts, bg_color)
			bg_shape.draw_polyline(pts, border_color, border_width, true)
		)
		wrapper.add_child(bg_shape)

		# Add procedural icon in center of the wrapper
		var center := CenterContainer.new()
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		wrapper.add_child(center)

		var texture_rect := TextureRect.new()
		texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		if tip_zero:
			texture_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			texture_rect.custom_minimum_size = Vector2.ONE * roundf(card_size * 0.50)
		
		# Generate custom color & tier icons based on tech type
		var icon_col := Color(0.5, 0.5, 0.5)
		var icon_tier := 1
		
		# Colour and glyph per branch
		var branch: String = node.branch if "branch" in node else "common"
		match branch:
			"common":     icon_col = Color(0.75, 0.7, 1.0);  icon_tier = 5
			"orbital":    icon_col = Color(0.6, 0.75, 0.95); icon_tier = 5
			"energy":     icon_col = Color(1.0, 0.75, 0.25); icon_tier = 3
			"production": icon_col = Color(0.95, 0.5, 0.3);  icon_tier = 2
			"processing": icon_col = Color(0.95, 0.62, 0.45); icon_tier = 2
			"science":    icon_col = Color(0.35, 0.7, 1.0);  icon_tier = 1
			"population": icon_col = Color(0.45, 0.95, 0.55); icon_tier = 1
			"trade":      icon_col = Color(1.0, 0.88, 0.3);  icon_tier = 4
			"public":     icon_col = Color(0.8, 0.8, 0.85);  icon_tier = 5
			"proximity", "distance": icon_col = Color(0.55, 0.9, 0.9); icon_tier = 4
			"geography":  icon_col = Color(0.65, 0.85, 0.5); icon_tier = 4
		if id == "root":
			icon_col = Color(0.9, 0.8, 0.4)
		if shape_type == 1:
			icon_tier = 4   # bonus diamonds share the grid glyph
		var teaser: bool = node.act2 if "act2" in node else false
		if teaser:
			icon_col = Color(0.5, 0.45, 0.65)

		# De-saturate color slightly if locked/unpurchasable
		if not unlocked and (tip_zero or not purchasable):
			icon_col = icon_col.lerp(Color(0.25, 0.27, 0.32), 0.65 if id != course_target else 0.20)
		elif purchasable:
			icon_col = icon_col.lightened(0.1)

		texture_rect.texture = TechIcon.make(icon_tier, icon_col)
		center.add_child(texture_rect)

		# Call out the advisor's current research while the whole tree is visible.
		if not unlocked and (id == course_target or (not tip_zero and purchasable)):
			var ring := Control.new()
			ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
			ring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			ring.pivot_offset = Vector2(card_size, card_size) * 0.5
			var ring_col := UIStyle.color(&"accent")
			ring.draw.connect(func() -> void:
				ring.draw_arc(Vector2(card_size, card_size) * 0.5, card_size * 0.46, 0.0, TAU, 32, ring_col, 1.5, true))
			wrapper.add_child(ring)
			var tw := ring.create_tween().set_loops()
			tw.tween_property(ring, "scale", Vector2(1.45, 1.45), 1.4).from(Vector2.ONE) \
				.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
			tw.parallel().tween_property(ring, "modulate:a", 0.0, 1.4).from(0.8)

		# its name under it, so the tree reads without hovering every node
		var name_l := Label.new()
		name_l.text = node.localized_name()
		if _font: name_l.add_theme_font_override("font", _font)
		name_l.add_theme_font_size_override("font_size", 9 if shape_type != 2 else 11)
		name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var name_width := 80.0 if tip_zero else 110.0
		name_l.custom_minimum_size = Vector2(name_width, 0)
		name_l.size = Vector2(name_width, 0)
		name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var name_col := UIStyle.color(&"text_muted")
		if unlocked:
			name_col = fam.lightened(0.25)
		elif purchasable and not tip_zero:
			name_col = UIStyle.color(&"text_bright")
		name_l.add_theme_color_override("font_color", Color(name_col, 0.9 if unlocked or (purchasable and not tip_zero) else 0.72))
		name_l.add_theme_color_override("font_outline_color", Color(UIStyle.color(&"panel_bg"), 0.9))
		name_l.add_theme_constant_override("outline_size", 4)
		name_l.position = node.pos + Vector2(-name_width * 0.5, card_size * 0.5 + 2.0)
		name_l.visible = _zoom >= NAME_MIN_ZOOM
		if id != "civilization_0_tree":   # its BUYOUT button sits there
			_nodes_container.add_child(name_l)
			_name_labels.append(name_l)

		# Display level badge at the bottom-center of the wrapper
		if max_lv > 1 and cur_lv > 0:
			var lv_badge := Label.new()
			if cur_lv >= max_lv:
				lv_badge.text = "MAX"
				lv_badge.add_theme_color_override("font_color", UIStyle.color(&"good")) # Green
			else:
				lv_badge.text = "%d" % cur_lv
				lv_badge.add_theme_color_override("font_color", UIStyle.color(&"neutral_stroke")) # Bright Gold/Amber
				
			if _font: lv_badge.add_theme_font_override("font", _font)
			lv_badge.add_theme_font_size_override("font_size", 12) # Enlarged Level Text (12 pt)
			lv_badge.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
			lv_badge.grow_horizontal = Control.GROW_DIRECTION_BOTH
			lv_badge.grow_vertical = Control.GROW_DIRECTION_BEGIN
			# Sit nicely at the bottom edge, bold
			lv_badge.offset_top = -15
			lv_badge.offset_bottom = 2
			lv_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
			wrapper.add_child(lv_badge)

		# Buyout under the previous tree's centre node (KARARLAR §8)
		if id == "civilization_0_tree":
			var bo_cost: float = st.call("buyout_cost", 0)
			var bo_block: String = st.call("buyout_block", 0)
			var bo := IconButton.create_text("BUYOUT", IconButton.Variant.POSITIVE, "%s sci" % Economy.fmt(bo_cost))
			bo.tooltip_text = bo_block   # why it can't be bought yet
			bo.disabled = bo_block != ""
			bo.position = Vector2(-80, card_size + 4)
			bo.min_size = Vector2(card_size + 160, 26)
			bo.pressed.connect(func() -> void:
				if st.call("buyout", 0):
					AudioManager.play("skill_buy")
				else:
					AudioManager.play("denied"))
			wrapper.add_child(bo)

		# Position absolute coordinate
		card.position = node.pos - Vector2(card_size * 0.5, card_size * 0.5)
		_nodes_container.add_child(card)
		_ui_nodes[id] = card

		# Tooltip definitions
		cur_lv = st.call("get_skill_level", id)
		max_lv = node.max_level
		
		# Show title. If it is leveled, we will put the level info at the top right inside body
		var tip_title: String = node.localized_name()
		var tip_body: Array = []
		var tip_cost := ""
		
		# Root is a dummy central core - format clean
		if id == "root":
			tip_body.append(node.localized_description())
		elif node.act2:
			tip_body.append(node.localized_description() + "\n\n[color=#9d8cff]✦ " + Narrative.ui("research.later") + " ✦[/color]")
		else:
			var body_str := ""
			# Format level information to show at the right top of the tooltip body
			if max_lv > 1:
				if cur_lv >= max_lv:
					body_str += "[right][color=#55f58c]MAX LEVEL[/color][/right]\n"
				else:
					body_str += "[right][color=#e5c24b]Level %d/%d[/color][/right]\n" % [cur_lv, max_lv]
				
			# Normal nodes — names of buildings and districts open nested tips
			body_str += Glossary.link(node.localized_description())
			
			var effect_text: String = Glossary.link(st.call("effect_text", id))
			for bid: String in node.grants:
				var def: BuildingDef = BuildingDef.find(bid)
				if def:
					effect_text = effect_text.replace(def.display_name, "[color=#fce205]" + def.display_name + "[/color]")
			if max_lv > 1:
				# Leveled Upgrades
				if cur_lv > 0:
					body_str += "\n\n[color=#55f58c]Current Level: %d/%d[/color]" % [cur_lv, max_lv]
				if cur_lv < max_lv:
					body_str += "\n[color=#55aaff]Effect: %s[/color]" % effect_text
				else:
					body_str += "\n\n[color=#55f58c]✦ MAX LEVEL ✦[/color]"
			else:
				# Single purchase upgrades
				body_str += "\n\n[color=#55aaff]Effect: " + effect_text + "[/color]"
				if unlocked:
					body_str += "\n\n[color=#55f58c]✦ UNLOCKED ✦[/color]"
			
			# a granted building whose cost names an undiscovered mineral stays hidden
			for gb: String in node.grants:
				var gdef := BuildingDef.find(gb)
				if gdef != null and not gdef.minerals_known():
					body_str += "\n[color=#ffaa44]%s shows up once a Production district has found the mineral it needs.[/color]" % gdef.display_name
					break

			# Cost handling: base × target level × cross-branch factor
			if cur_lv < max_lv:
				var next_cost: float = st.call("get_next_cost", id)
				tip_cost = "%s Science" % Economy.fmt(next_cost)
			# (why a price is higher isn't shown: players don't need it — playtest 30.10)

			# Requirements checking (ANY parent; every extra condition)
			if cur_lv == 0:
				if not st.call("parent_ok", id):
					var names: Array[String] = []
					for p in node.parents:
						if st.get("nodes").has(p):
							names.append(st.get("nodes")[p].name)
					body_str += "\n\n[color=#ff5544]Requires one of: " + ", ".join(names) + "[/color]"
				var gate_txt: String = st.call("gate_block", id)
				if gate_txt != "":
					body_str += "\n\n[color=#ffaa44]" + gate_txt + "[/color]"
				if not ColonyTutorial.permits_research(id):
					body_str += "\n\n[color=#ffaa44]Follow the advisor's current research.[/color]"
			
			tip_body.append(body_str)

		# Pivot offset at center for clean scaling
		card.pivot_offset = Vector2.ONE * (card_size * 0.5)

		var cap_cost := tip_cost
		card.mouse_entered.connect(func() -> void:
			AudioManager.play("hover")
			if unlocked or purchasable:
				CursorManager.set_state(CursorManager.State.POINTER)
			else:
				CursorManager.set_state(CursorManager.State.NORMAL)

			# Smooth scale up animation (Juicy Hover)
			var tween := create_tween()
			tween.tween_property(card, "scale", Vector2(1.15, 1.15), 0.15).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)

			# 10.11: no side panel (the old "Blueprint" box); the Effect line links the building
			TooltipManager.show_tip(tip_title, tip_body, cap_cost))
			
		card.mouse_exited.connect(func() -> void:
			CursorManager.set_state(CursorManager.State.NORMAL)
			
			# Smooth scale down animation
			var tween := create_tween()
			tween.tween_property(card, "scale", Vector2(1.0, 1.0), 0.15).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
			
			TooltipManager.hide_tip())

		# Input logic for purchase click
		var cap_id: String = id
		card.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				card.accept_event() # Stop propagation to canvas drag
				_click_node(cap_id, (e as InputEventMouseButton).double_click))

	_apply_tutorial_skill_overlay()

## A click on node `id` (Enter on the lit one): research it; `double` on a
## door (a tree's centre / the next tree's root) moves between civilizations.
func _click_node(id: String, double: bool) -> void:
	var st: Node = get_node("/root/SkillTree")
	AudioManager.play("click")   # nodes aren't buttons: click like one
	# fractal doors: the next tree's root, or this tree's centre (the tree before)
	if double:
		if id == "civilization_1_root":
			_show_civ(1)
			return
		if id == "civilization_0_tree":
			_show_civ(0)
			return
	if id == "civilization_0_tree" or id == "civilization_1_root":
		return   # single click on a door does nothing; buyout has its own button
	# During tutorial skill step, only unlock_mining is allowed
	var tm := get_node_or_null("/root/TutorialManager")
	if tm != null and tm._active and not tm._tutorial_done \
			and tm.get_action_step_type() == "skill" and id != "start_production":
		AudioManager.play("denied")
		return
	var cmd: GameCommand = st.call("research_command", id)
	if cmd.can_execute() == "":
		TooltipManager.hide_tip()
		AudioManager.play("skill_buy")
		cmd.execute()
	else:
		AudioManager.play("denied")

# ── Keys (10.11: keyboard-only play) ─────────────────────────────────────────
## Arrows / WASD light the nearest node that way (as if the mouse were on it:
## it grows, its tip shows), the camera keeps it on screen; Enter / Space
## researches it (on a centre node: to the other civilization); Q / E zoom.
## The mouse moving hands back to it.
var _kb_id := ""

func _kb_card() -> Control:
	return _ui_nodes.get(_kb_id, null) as Control if _kb_id != "" else null

func _kb_light(id: String) -> void:
	var old := _kb_card()
	if old != null and is_instance_valid(old):
		old.mouse_exited.emit()
	_kb_id = id
	var c := _kb_card()
	if c == null or not is_instance_valid(c):
		_kb_id = ""
		TooltipManager.set_focus_anchor(null)
		return
	TooltipManager.set_focus_anchor(c)
	c.mouse_entered.emit()
	# keep it on screen: a node near the edge brings the camera round to it
	var at := c.get_global_rect().get_center()
	var vp := get_viewport_rect()
	if not vp.grow(-140.0).has_point(at):
		_pos_t += vp.get_center() - at
		_pan_vel = Vector2.ZERO

func _kb_clear() -> void:
	var c := _kb_card()
	if c != null and is_instance_valid(c):
		c.mouse_exited.emit()
	_kb_id = ""
	TooltipManager.set_focus_anchor(null)

## The node nearest the screen centre (where the keys start).
func _kb_start() -> String:
	var mid := get_viewport_rect().get_center()
	var best := ""
	var best_d := INF
	for id: String in _ui_nodes:
		var c := _ui_nodes[id] as Control
		if c == null or not is_instance_valid(c) or not c.is_visible_in_tree():
			continue
		var d := c.get_global_rect().get_center().distance_squared_to(mid)
		if d < best_d:
			best_d = d
			best = id
	return best

## The nearest node from the lit one in `dir` (a cone either side of it).
func _kb_step(dir: Vector2) -> String:
	var cur := _kb_card()
	if cur == null:
		return _kb_start()
	var from := cur.get_global_rect().get_center()
	var best := ""
	var best_score := INF
	for id: String in _ui_nodes:
		if id == _kb_id:
			continue
		var c := _ui_nodes[id] as Control
		if c == null or not is_instance_valid(c) or not c.is_visible_in_tree():
			continue
		var d := c.get_global_rect().get_center() - from
		var along := d.dot(dir)
		if along <= 4.0:
			continue
		var side := absf(d.cross(dir))
		if side > along * 1.6:   # beyond ~58° off the way pressed
			continue
		var score := along + side * 2.0
		if score < best_score:
			best_score = score
			best = id
	return best

func _exit_tree() -> void:
	if _kb_id != "":   # a key-lit node's tip goes with the tree (no mouse_exited comes)
		TooltipManager.hide_tip()
	TooltipManager.set_focus_anchor(null)

## The mouse moving takes over (motion never reaches _unhandled_input: the GUI eats it).
func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _kb_id != "" \
			and (event as InputEventMouseMotion).relative.length_squared() > 4.0:
		_kb_clear()
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and _closes_tree(mb.global_position):
		_close_from_outside.call_deferred()   # after the press: the button still does its own thing

## A click on the HUD above the tree (a shortcut, a resource chip, Trade…)
## closes the tree, not just its Close button (revision 12.11). Not the Upgrade
## Tree button itself (it toggles the tree) and not while the game is paused.
func _closes_tree(at: Vector2) -> bool:
	if get_tree().paused or not is_visible_in_tree():
		return false
	var hit := get_viewport().gui_get_hovered_control()
	if hit == null or is_ancestor_of(hit) or not hit.get_global_rect().has_point(at):
		return false
	var hud := get_node_or_null("/root/HUDManager")
	var top: Variant = hud.get("_top_layer") if hud != null else null
	if top == null or not is_instance_valid(top) or hit.get_canvas_layer_node() != top:
		return false
	var skill_btns: Variant = hud.get("_skill_btns")
	var n: Node = hit
	while n != null and n != top:
		if skill_btns is Array and (skill_btns as Array).has(n):
			return false
		n = n.get_parent()
	return true

func _close_from_outside() -> void:
	if not is_inside_tree() or not SkillTreeView.is_open:
		return
	var hud := get_node_or_null("/root/HUDManager")
	if hud != null and hud.has_method("_try_close_skill_tree"):
		hud.call("_try_close_skill_tree")

func _unhandled_input(event: InputEvent) -> void:
	if PadScheme.chord_held:
		return
	var jb := event as InputEventJoypadButton   # the pad: D-pad/L-stick moves, LB/RB branches, LT/RT zooms, A researches, B closes
	if jb != null and jb.pressed:
		var jk := KEY_NONE
		match jb.button_index:
			JOY_BUTTON_DPAD_UP: jk = KEY_UP
			JOY_BUTTON_DPAD_DOWN: jk = KEY_DOWN
			JOY_BUTTON_DPAD_LEFT: jk = KEY_LEFT
			JOY_BUTTON_DPAD_RIGHT: jk = KEY_RIGHT
			JOY_BUTTON_A: jk = KEY_ENTER
			JOY_BUTTON_LEFT_SHOULDER:
				get_viewport().set_input_as_handled()
				_kb_jump_branch(-1)
				return
			JOY_BUTTON_RIGHT_SHOULDER:
				get_viewport().set_input_as_handled()
				_kb_jump_branch(1)
				return
			JOY_BUTTON_RIGHT_STICK:
				get_viewport().set_input_as_handled()
				var root_id := "root" if _ui_nodes.has("root") else _kb_start()
				if root_id != "":
					_kb_light(root_id)
					var rc := _kb_card()
					if rc != null:
						_pos_t += get_viewport_rect().get_center() - rc.get_global_rect().get_center()
						_pan_vel = Vector2.ZERO
					AudioManager.play("click")
				return
			JOY_BUTTON_B:
				get_viewport().set_input_as_handled()
				_close_btn.pressed.emit()
				return
		if jk == KEY_NONE:
			return
		var fake := InputEventKey.new()
		fake.keycode = jk
		fake.physical_keycode = jk
		fake.pressed = true
		event = fake
	var k := event as InputEventKey
	if k == null or not k.pressed or k.ctrl_pressed or k.meta_pressed:
		return
	var key := k.physical_keycode if k.physical_keycode != KEY_NONE else k.keycode
	var dir := Vector2.ZERO
	match key:
		KEY_LEFT, KEY_A: dir = Vector2.LEFT
		KEY_RIGHT, KEY_D: dir = Vector2.RIGHT
		KEY_UP, KEY_W: dir = Vector2.UP
		KEY_DOWN, KEY_S: dir = Vector2.DOWN
	if dir != Vector2.ZERO:
		get_viewport().set_input_as_handled()
		var next := _kb_start() if _kb_card() == null else _kb_step(dir)
		if next != "" and next != _kb_id:
			_kb_light(next)
		return
	if key == KEY_Q or key == KEY_E:
		get_viewport().set_input_as_handled()
		var at := _kb_card().get_global_rect().get_center() if _kb_card() != null else get_viewport_rect().get_center()
		_zoom_at(at, 1.0 / 1.15 if key == KEY_Q else 1.15)
		return
	if not k.echo and key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE] and _kb_id != "":
		get_viewport().set_input_as_handled()
		var id := _kb_id
		_click_node(id, id == "civilization_0_tree" or id == "civilization_1_root")

func _apply_tutorial_skill_overlay() -> void:
	var tm := get_node_or_null("/root/TutorialManager")
	if tm == null or not tm._active or tm._tutorial_done or tm.get_action_step_type() != "skill":
		return
	var target_id := "start_production"
	for nid in _ui_nodes:
		var card: PanelContainer = _ui_nodes[nid]
		if not is_instance_valid(card): continue
		if nid == target_id:
			var tw := card.create_tween().set_loops()
			tw.tween_property(card, "modulate", Color(1.6, 1.55, 0.7, 1.0), 0.55)
			tw.tween_property(card, "modulate", Color(1.0, 1.0, 1.0, 1.0), 0.55)

## Distances (node space) the background's orbit rings are drawn at: one per
## band of the visible nodes' distances from the centre.
var _ring_radii: Array[float] = []

func _update_ring_radii() -> void:
	_ring_radii.clear()
	if SkillTreeView._view_civ == 0:
		return
	var st: Node = get_node("/root/SkillTree")
	var seen := {}
	for id in st.get("nodes").keys():
		if not _in_view(st, id):
			continue
		var d: float = (st.get("nodes")[id].pos as Vector2).length()
		if d < 40.0:
			continue
		seen[int(round(d / 120.0))] = true
	for b: int in seen:
		_ring_radii.append(float(b) * 120.0)

## Light that runs out along owned links: how fast (link lengths per second).
const PULSE_SPEED := 0.35

func _draw_connections() -> void:
	var draw_offset := Vector2(10000, 10000)
	if SkillTreeView._view_civ == 0:
		_draw_tip_zero_connections(draw_offset)
		return
	var st: Node = get_node("/root/SkillTree")
	var now := float(Time.get_ticks_msec()) / 1000.0
	_draw_family_labels(st, draw_offset)
	
	for id in st.get("nodes").keys():
		var node = st.get("nodes")[id]
		# Only draw if child node is visible
		if not _in_view(st, id):
			continue
			
		var parent_idx := -1
		for parent_id in node.parents:
			parent_idx += 1
			if not st.get("nodes").has(parent_id) or not _in_view(st, parent_id):
				continue
			# only the main (first) parent is drawn: alternative ("any one of")
			# parents tangled the tree (playtest 30.10); the tooltip lists them
			if parent_idx > 0 and node.line != "bridge":
				continue
			# lines stay apart: a link to another line's node (an ANY alternative)
			# isn't drawn — the tooltip still lists it
			var p_line: String = st.get("nodes")[parent_id].line
			var is_bridge: bool = node.line == "bridge"   # joins two lines: both links drawn
			if not is_bridge and parent_id != "root" and parent_id != "civilization_0_tree" \
					and p_line != node.line and p_line != "exploration":   # Orbit / Moon hang off Exploration
				continue

			# Offset drawing coordinates to account for _connections_draw's -10000 position shift
			var start_pos: Vector2 = st.get("nodes")[parent_id].pos + draw_offset
			var end_pos: Vector2 = node.pos + draw_offset

			# Determine line color
			var is_active: bool = st.call("is_unlocked", parent_id) and st.call("is_unlocked", id)
			var fam: Color = LINE_COLORS.get(p_line if is_bridge else node.line, Color(0.15, 0.85, 0.95))
			var line_col := Color(fam, 0.95) if is_active else Color(fam.darkened(0.55), 0.55)
			if parent_idx > 0 and not is_bridge:   # alternative (ANY) parent: a thinner, fainter trace
				line_col.a *= 0.45
			
			var p_shape: int = st.get("nodes")[parent_id].get("shape") if "shape" in st.get("nodes")[parent_id] else 0
			var c_shape: int = node.get("shape") if "shape" in node else 0
			var is_main_path: bool = p_shape != 1 and c_shape != 1 # 1 is DIAMOND

			var line_width := (8.0 if is_main_path else 4.0) if is_active else (4.0 if is_main_path else 2.0)
			if node.line == "exploration" and node.get("common"):
				line_width += 2.0   # the road to the next world stands out
			if parent_idx > 0 and not is_bridge:
				line_width *= 0.5

			# straight links: lines fork at any angle (PoE-style), no grid routing.
			# Bridge links follow the outer ring: an arc around the centre.
			var pts := PackedVector2Array([start_pos, end_pos])
			if is_bridge:
				pts = _ring_arc(start_pos - draw_offset, end_pos - draw_offset, draw_offset)
			if is_active:   # a soft glow under owned links
				_connections_draw.draw_polyline(pts, Color(fam, 0.16), line_width * 2.8, true)
			_connections_draw.draw_polyline(pts, line_col, line_width, true)
			# a pulse of light runs outward along owned links
			if is_active and not is_bridge:
				var t := fposmod(now * PULSE_SPEED + float(hash(id) % 1000) / 1000.0, 1.0)
				_connections_draw.draw_circle(start_pos.lerp(end_pos, t), line_width * 0.55,
					Color(fam.lightened(0.5), 0.85 * sin(t * PI)))

func _draw_tip_zero_connections(offset: Vector2) -> void:
	_connections_draw.draw_set_transform(offset)
	for link: Dictionary in SkillTree.tip_zero_links:
		if not _ui_nodes.has(link["a"]) or not _ui_nodes.has(link["b"]):
			continue   # Developer partial-visibility mode.
		var line := String(link["line"])
		var style := String(link["style"])
		var fam: Color = LINE_COLORS.get(line, UIStyle.color(&"neutral_stroke"))
		var active := SkillTree.is_unlocked(String(link["a"])) and SkillTree.is_unlocked(String(link["b"]))
		var main := style in ["rim", "outline", "crossing"] or line == "exploration"
		var width := 2.4 if main else 1.4
		var col := Color(fam, 0.26 if main else 0.17)
		if active:
			col = fam.lightened(0.32)
			width += 2.2
		_connections_draw.draw_polyline(link["points"], col, maxf(width, 1.0 / _zoom), true)
	if _font != null:
		var font_size := clampi(roundi(12.0 / _zoom), 13, 48)
		for label: String in SkillTree.TIP_ZERO_LAYOUT.LABELS:
			var entry: Array = SkillTree.TIP_ZERO_LAYOUT.LABELS[label]
			var at: Vector2 = SkillTree.TIP_ZERO_LAYOUT.position(entry[0])
			var text_size := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
			var col: Color = LINE_COLORS.get(entry[1], UIStyle.color(&"text_bright"))
			_connections_draw.draw_string(_font, at + Vector2(-text_size.x * 0.5, font_size * 0.35), label,
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, col.lightened(0.25))
	_connections_draw.draw_set_transform(Vector2.ZERO)

var _zoom: float = 1.0

## Each line's name, large and faint, past the end of its farthest visible node:
## the tree's arms read as families (playtest 07.11 K).
func _draw_family_labels(st: Node, draw_offset: Vector2) -> void:
	if _font == null:
		return
	var far := {}   # line -> farthest distance along its direction
	for id in st.get("nodes").keys():
		if not _in_view(st, id):
			continue
		var line: String = String(st.get("nodes")[id].line)
		if not SkillTree.LINE_DIRS.has(line):
			continue
		var d: float = (st.get("nodes")[id].pos as Vector2).dot(SkillTree.LINE_DIRS[line])
		far[line] = maxf(float(far.get(line, 0.0)), d)
	for line: String in far:
		var dir: Vector2 = SkillTree.LINE_DIRS[line]
		var col: Color = LINE_COLORS.get(line, Color(0.75, 0.70, 1.0))
		var text := line.to_upper()
		var sz := 20
		var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		# clear of the last node: past it by its half-size, plus half the word
		# along the arm's sideways part (a long word on a side arm needs more room)
		var at: Vector2 = dir * (float(far[line]) + 50.0 + absf(dir.x) * w * 0.5 + absf(dir.y) * sz) + draw_offset
		_connections_draw.draw_string(_font, at + Vector2(-w * 0.5, sz * 0.35), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, sz, Color(col, 0.32))

## Points of an arc from `a` to `b` around the tree's centre (node space),
## blending radius and angle — how bridge links run along the outer ring.
static func _ring_arc(a: Vector2, b: Vector2, offset: Vector2) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var r0 := a.length()
	var r1 := b.length()
	var a0 := a.angle()
	var da := wrapf(b.angle() - a0, -PI, PI)
	const STEPS := 24
	for k in STEPS + 1:
		var t := float(k) / float(STEPS)
		pts.append(Vector2.from_angle(a0 + da * t) * lerpf(r0, r1, t) + offset)
	return pts

## Colour of each research line (SkillTree.LINE_DIRS).
const LINE_COLORS := {
	"exploration": Color(0.78, 0.82, 0.88),
	"bridge":      Color(0.72, 0.76, 0.82),
	"planning":    Color(0.55, 0.90, 0.90),
	"energy":      Color(0.70, 0.60, 0.97),
	"population":  Color(0.35, 0.80, 0.79),
	"trade":       Color(0.98, 0.66, 0.40),
	"science":     Color(0.35, 0.70, 1.0),
	"industry":    Color(0.47, 0.82, 0.58),
	"admin":       Color(0.80, 0.80, 0.85),
	"orbital":     Color(0.55, 0.72, 1.0),
	"lunar":       Color(0.85, 0.85, 0.72),
}

func _on_skill_unlocked(_id: String) -> void:
	# Refresh ownership styling, costs and requirements.
	_build_tree_graph()
	if _kb_id != "":   # the keys stay on the node just researched
		(func() -> void: _kb_light(_kb_id)).call_deferred()
	_update_ring_radii()
	_connections_draw.queue_redraw()
	_bg.queue_redraw()

var _stick_dir := Vector2i.ZERO
var _stick_timer := 0.0

## Jumps between technology branches (lines) around the tree with LB / RB.
func _kb_jump_branch(step: int) -> void:
	var st: Node = get_node_or_null("/root/SkillTree")
	if st == null:
		return
	var nodes: Dictionary = st.get("nodes")
	var center_g := _center_ctrl.global_position
	var by_line: Dictionary = {}   # line -> { angle, buy_id, buy_d, any_id, any_d }
	for id: String in _ui_nodes:
		if id == "root":
			continue
		var c := _ui_nodes[id] as Control
		if c == null or not is_instance_valid(c) or not c.is_visible_in_tree():
			continue
		var nd = nodes.get(id)
		var line := String(nd.line) if nd != null and "line" in nd else ""
		if line == "":
			continue
		var off := c.get_global_rect().get_center() - center_g
		var d2 := off.length_squared()
		var can_buy := bool(st.call("can_purchase", id))
		if not by_line.has(line):
			by_line[line] = {
				"line": line,
				"angle": off.angle(),
				"buy_id": id if can_buy else "",
				"buy_d": d2 if can_buy else INF,
				"any_id": id,
				"any_d": d2,
			}
		else:
			var b: Dictionary = by_line[line]
			if d2 < float(b["any_d"]):
				b["any_id"] = id
				b["any_d"] = d2
				b["angle"] = off.angle()
			if can_buy and d2 < float(b["buy_d"]):
				b["buy_id"] = id
				b["buy_d"] = d2
	if by_line.is_empty():
		return
	var branches: Array = by_line.values()
	branches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["angle"]) < float(b["angle"]))
	var cur_line := ""
	if _kb_id != "" and nodes.has(_kb_id):
		var cur_nd = nodes[_kb_id]
		cur_line = String(cur_nd.line) if cur_nd != null and "line" in cur_nd else ""
	var cur_idx := -1
	for i in branches.size():
		if String(branches[i]["line"]) == cur_line:
			cur_idx = i
			break
	var next_idx := (0 if step > 0 else branches.size() - 1) if cur_idx < 0 \
		else posmod(cur_idx + step, branches.size())
	var pick: Dictionary = branches[next_idx]
	var target_id := String(pick["buy_id"]) if String(pick["buy_id"]) != "" else String(pick["any_id"])
	if target_id == "":
		return
	AudioManager.play("hover")
	_kb_light(target_id)
	var tc := _kb_card()
	if tc != null:
		_pos_t += get_viewport_rect().get_center() - tc.get_global_rect().get_center()
		_pan_vel = Vector2.ZERO

func _tick_pad(delta: float) -> void:
	if PadScheme.chord_held or get_tree().paused:
		_stick_dir = Vector2i.ZERO
		return
	# Left stick steps between nodes like D-pad
	var lx := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var ly := Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	var ndir := Vector2i.ZERO
	if absf(lx) >= 0.45 or absf(ly) >= 0.45:
		if absf(ly) >= absf(lx):
			ndir = Vector2i(0, 1 if ly > 0.0 else -1)
		else:
			ndir = Vector2i(1 if lx > 0.0 else -1, 0)
	if ndir != Vector2i.ZERO:
		var fire := false
		if ndir != _stick_dir:
			_stick_dir = ndir
			_stick_timer = 0.26
			fire = true
		else:
			_stick_timer -= delta
			if _stick_timer <= 0.0:
				_stick_timer = 0.11
				fire = true
		if fire:
			var next := _kb_start() if _kb_card() == null else _kb_step(Vector2(ndir.x, ndir.y))
			if next != "" and next != _kb_id:
				AudioManager.play("hover")
				_kb_light(next)
	else:
		_stick_dir = Vector2i.ZERO
		_stick_timer = 0.0

	# Right stick freely pans the tree canvas
	var rx := Input.get_joy_axis(0, JOY_AXIS_RIGHT_X)
	var ry := Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y)
	if absf(rx) > 0.15 or absf(ry) > 0.15:
		_pos_t -= Vector2(rx if absf(rx) > 0.15 else 0.0, ry if absf(ry) > 0.15 else 0.0) * 680.0 * delta
		_pan_vel = Vector2.ZERO

	# LT / RT zooms out / in (consistent with PlanetaryView)
	var lt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	var rt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT)
	if lt > 0.15 or rt > 0.15:
		var zdir := (rt if rt > 0.15 else 0.0) - (lt if lt > 0.15 else 0.0)
		if absf(zdir) > 0.01:
			var at := _kb_card().get_global_rect().get_center() if _kb_card() != null else get_viewport_rect().get_center()
			_zoom_at(at, pow(1.8, zdir * delta))

func _process(delta: float) -> void:
	_tick_pad(delta)
	if SkillTreeView._view_civ > 0:
		_connections_draw.queue_redraw()   # pulses along owned links in the preview
	var names_on := _zoom >= NAME_MIN_ZOOM
	if not _name_labels.is_empty() and _name_labels[0].visible != names_on:
		for l in _name_labels:
			if is_instance_valid(l):
				l.visible = names_on
	if not _is_dragging and _pan_vel != Vector2.ZERO:
		_pos_t += _pan_vel * delta
		_pan_vel *= exp(-delta * PAN_FRICTION)
		if _pan_vel.length_squared() < 25.0:
			_pan_vel = Vector2.ZERO
	if _center_ctrl.position.is_equal_approx(_pos_t) and is_equal_approx(_zoom, _zoom_t):
		return
	# screen pos is linear in position and scale, so easing both by the same k
	# keeps the point under the cursor put while a zoom plays out
	var k := 1.0 - exp(-delta * CAM_EASE)
	_zoom = lerpf(_zoom, _zoom_t, k)
	_center_ctrl.position = _center_ctrl.position.lerp(_pos_t, k)
	if _center_ctrl.position.distance_squared_to(_pos_t) < 0.01 and absf(_zoom - _zoom_t) < 0.0005:
		_center_ctrl.position = _pos_t
		_zoom = _zoom_t
	_center_ctrl.scale = Vector2(_zoom, _zoom)
	_connections_draw.queue_redraw()
	_bg.queue_redraw()

## Zooms toward `factor` × the target zoom, keeping `at` (global) under the cursor.
func _zoom_at(at: Vector2, factor: float) -> void:
	var minimum := TIP_ZERO_MIN_ZOOM if SkillTreeView._view_civ == 0 else 0.25
	var new_zoom := clampf(_zoom_t * factor, minimum, 2.0)
	_pos_t = at + (_pos_t - at) * (new_zoom / _zoom_t)
	_zoom_t = new_zoom

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_is_dragging = true
				_drag_offset = _pos_t - mb.global_position
				_pan_vel = Vector2.ZERO
				_last_pan_usec = Time.get_ticks_usec()
				CursorManager.set_state(CursorManager.State.GRAB)
			else:
				if Time.get_ticks_usec() - _last_pan_usec > 100000:
					_pan_vel = Vector2.ZERO   # held still before letting go: no fling
				_is_dragging = false
				CursorManager.set_state(CursorManager.State.NORMAL)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.global_position, 1.15)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.global_position, 1.0 / 1.15)

	elif event is InputEventMagnifyGesture:
		# Trackpad Pinch to Zoom
		var mag := event as InputEventMagnifyGesture
		_zoom_at(mag.position, mag.factor)

	elif event is InputEventPanGesture:
		# Trackpad Two Finger Scroll (Panning)
		var pan := event as InputEventPanGesture
		# Pan delta is usually very small, needs a multiplier
		_pos_t -= pan.delta * 25.0

	elif event is InputEventMouseMotion and _is_dragging:
		var mm := event as InputEventMouseMotion
		var new_t := mm.global_position + _drag_offset
		var now := Time.get_ticks_usec()
		var dt := clampf(float(now - _last_pan_usec) / 1e6, 0.004, 0.1)
		_last_pan_usec = now
		_pan_vel = _pan_vel.lerp((new_t - _pos_t) / dt, 0.5)
		_pos_t = new_t
