class_name CompanionGallery
extends Control

## AGENTS (10.11: was Companions): the collectable Agents; one sits in each
## open ministry of the Government (GovernmentPanel) and gives their bonus.
## Opened for a ministry (`open(host, ministry)`, the Chancellery by default),
## APPOINT puts the picked Agent there: free once the sitting one's term is
## over, before that for credits (GameState.early_appoint_cost).
## Before: the advisors (docs/design/narrative/ADVISORS.md, UI.md "Companions"): the two
## caretakers, Bolo and Burkai, and a ??? for who is still to come. One of them
## is the ACTIVE advisor and gives their bonus; the others can be appointed
## once met, after the tutorial and once the active one's five-year term is
## over (the reason or the time left shows by ASSIGN). Laid out like the save
## slots: ‹ BACK above a hero ("Advisor: …" / COMPANIONS), the list card and,
## beside it, the picked one standing full height with, at their feet, a small
## hero (role / NAME) over a card with their bonus, words and ASSIGN. Before
## they are met: a dark silhouette, Narrative.ui("agents.unknown") / ??? and where to look.
## Esc, ‹ BACK or a click outside closes it.
## Layout: scenes/ui/excavation/CompanionGallery.tscn.

const SCENE_PATH := "res://scenes/ui/excavation/CompanionGallery.tscn"
const LAYER := 235
const NAME_SIZE := 26   # the name hero over their words: smaller than the page's
## Who is still to come (later civilizations): a silhouette, no profile. Ids
## FUTURE + n; enough of them that UNMET_SHOWN unmet Agents stand in the list
## (playtest 12.11: 10–12 silhouettes, none giving away who they are).
const FUTURE := "__future"
const UNMET_SHOWN := 11

const PORTRAIT_SCALE := 1.07

@onready var _card: Control = $Center/Card
@onready var _list: VBoxContainer = $Center/Card/Row/ListCard/Scroll/List
@onready var _detail: Control = $Center/Card/Row/Detail
@onready var _portrait: TextureRect = $Center/Card/Row/Detail/Portrait
@onready var _name: HeroHeader = $Center/Card/Row/Detail/Foot/NameHero
@onready var _bonus: RichTextLabel = $Center/Card/Row/Detail/Foot/BioCard/Info/Bonus
@onready var _bio: RichTextLabel = $Center/Card/Row/Detail/Foot/BioCard/Info/Bio

var _items: Array[ListItem] = []
var _ids: Array[String] = []
var _status: RichTextLabel = null
var _assign: IconButton = null
var _personal: IconButton = null
var _invite: IconButton = null   # Bolo's people's offer, when it waits
var _picked := ""
var ministry := "chancellery"   # where APPOINT puts the picked Agent (GameState.CHANCELLERY)
var on_closed := Callable()

static func open(host: Node, for_ministry: String = "chancellery", closed_cb := Callable()) -> void:
	var layer := CanvasLayer.new()
	layer.layer = LAYER
	# runs while the game is paused: LISTEN TO BOLO closes it as her scene
	# starts and pauses the game, and its closing must not stop half-way
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	host.get_tree().root.add_child(layer)
	var g := (load(SCENE_PATH) as PackedScene).instantiate() as CompanionGallery
	g.ministry = for_ministry
	g.on_closed = closed_cb
	layer.add_child(g)
	AudioManager.play("click")

func _title_of(ministry_id: String) -> String:
	return String(GameState.ministry_def(ministry_id).get("title", "Minister"))

func _ready() -> void:
	_name.set_title_size(NAME_SIZE)
	_name.set_outline()   # over the Agent's portrait
	var back := LeftPanel.back_button(Narrative.ui("button.back"))
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.pressed.connect(func() -> void:
		AudioManager.play("click")
		_close())
	_card.add_child(back)
	_card.move_child(back, 0)
	($Dim as Control).gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			_close())
	# under the words: why they can't be appointed yet (or their office); the
	# buttons stand under the card
	var info := _bio.get_parent() as VBoxContainer
	_status = RichTextLabel.new()
	_status.bbcode_enabled = true
	_status.fit_content = true
	_status.scroll_active = false
	_status.clip_contents = false
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override(&"normal_font_size", 11)
	info.add_child(_status)
	_assign = IconButton.create(Narrative.ui("agents.appoint_as", {"office": _title_of(ministry)}).to_upper(), "confirm", IconButton.Variant.POSITIVE)
	_assign.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_assign.pressed.connect(_on_assign)
	# what appointing changes (whose bonus goes, whose comes, the price) is its
	# tip; the card keeps only why it can't be done
	_assign.mouse_entered.connect(func() -> void:
		TooltipManager.live(func() -> void:
			TooltipManager.show_tip(_assign.label_text.capitalize(), _appoint_tip())))
	_assign.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override(&"separation", 6)
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	($Center/Card/Row/Detail/Foot as VBoxContainer).add_child(actions)
	actions.add_child(_assign)
	_invite = IconButton.create(Narrative.ui("agents.bolo_invite"), "notes", IconButton.Variant.DEFAULT)
	_invite.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_invite.pressed.connect(func() -> void:
		AudioManager.play("click")
		on_closed = Callable()   # not back to Government: the scene plays next
		_close()   # the scene plays in the panel under this screen
		Excavations.hear_bolo_invitation())
	actions.add_child(_invite)
	_personal = IconButton.create(Narrative.ui("agents.personal"), "notes", IconButton.Variant.DEFAULT)
	_personal.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_personal.pressed.connect(_hear_personal_scene)
	actions.add_child(_personal)
	# the portrait a little larger than its room (PORTRAIT_SCALE), about its centre
	_portrait.resized.connect(func() -> void: _portrait.pivot_offset = _portrait.size * 0.5)
	_portrait.scale = Vector2.ONE * PORTRAIT_SCALE
	_build_list()
	_pick(GameState.active_advisor if GameState.active_advisor != "" else _ids[0])
	StoryDialog.pop_in(_card)
	RowReveal.play(_card)

func _build_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	_items.clear()
	_ids.clear()
	var unmet := 0
	var sitting := CompanionDef.find(GameState.minister_of(ministry))
	var hero := $Center/Card/Hero as HeroHeader
	hero.title = Narrative.ui("agents.title")
	hero.caption = "%s: %s" % [_title_of(ministry), sitting.display_name] if sitting != null else Narrative.ui("agents.office_vacant", {"office": _title_of(ministry)})
	for def: CompanionDef in CompanionDef.all():
		var met := GameState.unlocked_advisors.has(def.companion_id)
		if not met:
			unmet += 1
		var office := GameState.ministry_of(def.companion_id)
		var it := ListItem.create(def.display_name.to_upper() if met else "???", "population" if met else "unknown",
			_title_of(office).to_upper() if office != "" else "", [], ("%s  //  Lv %d" % [def.role, GameState.agent_level(def.companion_id)]) if met else Narrative.ui("agents.unknown"))
		_add_item(it, def.companion_id)
	for n in maxi(UNMET_SHOWN - unmet, 1):
		_add_item(ListItem.create("???", "unknown", "", [], Narrative.ui("agents.unknown")), FUTURE + str(n))

func _add_item(it: ListItem, id: String) -> void:
	it.pressed.connect(func() -> void:
		AudioManager.play("click")
		_pick(id))
	_list.add_child(it)
	_items.append(it)
	_ids.append(id)

func _pick(id: String) -> void:
	_picked = id
	for n in _items.size():
		_items[n].selected = _ids[n] == id
	var def := CompanionDef.find(id) if not id.begins_with(FUTURE) else null
	var met := def != null and GameState.unlocked_advisors.has(id)
	var tex: Texture2D = def.portrait if def != null else load(CompanionDef.FALLBACK_PORTRAIT) as Texture2D
	_portrait.texture = tex
	_portrait.visible = tex != null
	_portrait.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if tex != null and tex.get_width() <= 512 \
		else CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# not met: a black silhouette, nothing of who they are (playtest 12.11)
	_portrait.modulate = Color.WHITE if met else Color(0, 0, 0, 1)
	_name.caption = def.role if met else Narrative.ui("agents.unknown")
	_name.title = def.display_name.to_upper() if met else "???"
	_bonus.text = def.bonus_bb(11) if def != null else ""
	_bonus.visible = met and ministry != GameState.PRESS_ASSISTANT
	_bio.text = def.bio if met else (def.hint if def != null else Narrative.ui("agents.future"))
	_refresh_assign()
	_detail.modulate.a = 0.0
	create_tween().tween_property(_detail, "modulate:a", 1.0, 0.15)

## ACTIVE, or ASSIGN with why it can't be done yet (the term's time left …).
func _refresh_assign() -> void:
	_invite.visible = _picked == "bolo" and Excavations.bolo_invitation_ready()
	_personal.visible = not Narrative.next_personal_scene(_picked).is_empty()
	var def := CompanionDef.find(_picked) if not _picked.begins_with(FUTURE) else null
	var met := def != null and GameState.unlocked_advisors.has(_picked)
	if not met:
		_status.visible = false
		_assign.visible = false
		return
	_status.visible = true
	var office := GameState.ministry_of(_picked)
	if office != "":
		_assign.visible = false
		var left := GameState.ministry_ready_at(office) - GameState.calendar_seconds
		_status.text = "[color=#%s]%s[/color]%s" % [UIStyle.hex(&"good"), Narrative.ui("agents.sitting", {"office": _title_of(office)}),
			("  " + Narrative.ui("agents.remaining", {"duration": GameState.calendar_span_text(left)})) if left > 0.0 else ""]
		return
	var hard := GameState.appoint_block(_picked, ministry)
	var cost := GameState.early_appoint_cost(ministry) if hard == "" else 0.0
	_assign.visible = true
	_assign.disabled = hard != "" or (cost > 0.0 and GameState.credits < cost)
	_assign.counter_items = PackedStringArray(["credits:" + HUDManager.fmt_credits(cost)]) if cost > 0.0 else PackedStringArray()
	var dim := UIStyle.hex(&"text_subtle")
	if hard != "":
		_status.text = "[color=#%s]%s[/color]" % [dim, hard]
	else:   # what it changes and costs: the button's tip (_appoint_tip)
		_status.visible = false

## APPOINT's tip: the ministry's minister now → the picked Agent, the bonus
## that ends and the one that starts, and what it costs.
func _appoint_tip() -> String:
	var def := CompanionDef.find(_picked) if not _picked.begins_with(FUTURE) else null
	if def == null:
		return ""
	var dim := UIStyle.hex(&"text_subtle")
	var sitting := CompanionDef.find(GameState.minister_of(ministry))
	var lines: Array[String] = []
	lines.append("[color=#%s]%s[/color]  %s  >  %s" % [dim, _title_of(ministry),
		sitting.display_name if sitting != null else Narrative.ui("agents.vacant"), def.display_name])
	if ministry == GameState.PRESS_ASSISTANT:
		lines.append(Narrative.tooltip("government.press"))
	else:
		if sitting != null:
			lines.append("[color=#%s]%s[/color]  %s" % [UIStyle.hex(&"bad"), Narrative.ui("agents.ends"), sitting.bonus_bb(12)])
		lines.append("[color=#%s]%s[/color]  %s" % [UIStyle.hex(&"good"), Narrative.ui("agents.starts"), def.bonus_bb(12)])
	var cost := GameState.early_appoint_cost(ministry)
	if cost > 0.0:
		if _is_tutorial_bolo_handover():
			lines.append(_bolo_handover_text(cost))
		else:
			var left := GameState.ministry_ready_at(ministry) - GameState.calendar_seconds
			lines.append("[color=#%s]%s[/color]  %s %s" % [dim, Narrative.tooltip("agents.appoint_cost", {
				"agent": sitting.display_name if sitting != null else Narrative.ui("agents.minister"),
				"duration": GameState.calendar_span_text(left)}),
				UIIcons.bb(Economy.CREDITS, 12, Economy.color_of(Economy.CREDITS)), HUDManager.fmt_credits(cost)])
	lines.append("[color=#%s]%s[/color]" % [dim, Narrative.tooltip("agents.term", {"agent": def.display_name})])
	return "\n".join(lines)

func _on_assign() -> void:
	if _is_tutorial_bolo_handover():
		TooltipManager.hide_tip()
		ConfirmPanel.ask(self, _assign.label_text.capitalize(), _bolo_handover_text(GameState.early_appoint_cost(ministry)),
			_assign.label_text, _assign_picked, false)
		return
	_assign_picked()

func _is_tutorial_bolo_handover() -> bool:
	return (_picked == "bolo" and ministry == GameState.CHANCELLERY
		and ColonyTutorial.active() and ColonyTutorial.step() == "bolo")

func _bolo_handover_text(cost: float) -> String:
	var amount := HUDManager.fmt_credits(cost) + " " + Economy.display_name(Economy.CREDITS)
	return Narrative.csv_text(Narrative.TOOLTIPS_CSV, "tooltip.bolo.handover_fee", {"handover_cost": amount})

func _hear_personal_scene() -> void:
	var id := Narrative.next_personal_scene(_picked)
	var advisor := CompanionDef.find(_picked)
	if id.is_empty() or advisor == null:
		return
	var line := Narrative.csv_text(Narrative.SCENES_CSV, id)
	if line.is_empty() or not Narrative.play("personal", {"id": id, "now": true,
		"lines": [[advisor.display_name, line]], "on_done": func(_exit: String) -> void: GameState.save()}):
		return
	AudioManager.play("click")
	on_closed = Callable()
	_close()

func _assign_picked() -> void:
	var handover := _is_tutorial_bolo_handover()
	if _picked.begins_with(FUTURE) or not GameState.appoint_now(_picked, ministry):
		AudioManager.play("error")
		return
	AudioManager.play("click")
	if handover:
		on_closed = Callable()
		_close()
		return
	_build_list()
	_pick(_picked)

func _process(_delta: float) -> void:
	if _status != null:
		_refresh_assign()   # the term's time left (and the price) counts down while it is open

func _unhandled_input(event: InputEvent) -> void:
	if PadScheme.chord_held:
		return
	if (event is InputEventKey and (event as InputEventKey).pressed and (event as InputEventKey).keycode == KEY_ESCAPE) \
			or (event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed \
				and (event as InputEventJoypadButton).button_index == JOY_BUTTON_B):
		get_viewport().set_input_as_handled()
		AudioManager.play("click")
		_close()

func _close() -> void:
	StoryDialog.pop_out(_card, get_parent())
	if on_closed.is_valid():
		on_closed.call_deferred()
