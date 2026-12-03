class_name StoryDialog
extends Control

## An excavation, start to end (laid out as a wide, low story card with the
## site's name as a hero right above it, the choices stacked down its left, and
## behind both, large, the speaker's portrait or the scene's icon): the site; its opening (a VSM graph's "start"
## entry); the price and how long it takes; the crews at work; when they're done,
## the rest of the story ("return" entry) with its choices; what it paid and who
## joined. Opened again from the map mark, it picks up at the stage the dig is at.
## Layout: scenes/ui/excavation/StoryDialog.tscn.

const SCENE_PATH := "res://scenes/ui/excavation/StoryDialog.tscn"
const LAYER := 235
## How fast story text types itself, in characters per second.
const TYPE_CPS := 55.0

enum Page { SITE, OPENING, PAY, DIGGING, RETURN, END }

var site: ExcavationSiteDef
var _page := Page.SITE
var _mgr: VSMManager = null
var _typing: Tween = null
var _next_tip := ""   # the main button's tip: what its step brings (EXCAVATE: time, returns)

@onready var _card: Control = $Center/Card
@onready var _hero: HeroHeader = $Center/Card/Front/Hero
@onready var _scene_icon: TextureRect = $Center/Card/Art/SceneIcon
@onready var _portrait: TextureRect = $Center/Card/Art/Portrait
@onready var _speaker: Label = $Center/Card/Front/Panel/Col/Speaker
@onready var _body: RichTextLabel = $Center/Card/Front/Panel/Col/Body
@onready var _details: Control = $Center/Card/Front/Panel/Col/Details
@onready var _time_row: InfoRow = $Center/Card/Front/Panel/Col/Details/TimeRow
@onready var _returns: RichTextLabel = $Center/Card/Front/Panel/Col/Details/ReturnsRow/Value
@onready var _time_box: PanelContainer = $Center/Card/Front/Panel/Col/TimeBox
@onready var _time: Label = $Center/Card/Front/Panel/Col/TimeBox/Time
@onready var _rewards: RichTextLabel = $Center/Card/Front/Panel/Col/Rewards
@onready var _block: RichTextLabel = $Center/Card/Front/Panel/Col/Block
@onready var _choices: VBoxContainer = $Center/Card/Front/Panel/Col/Choices
@onready var _buttons: Control = $Center/Card/Front/Panel/Col/Buttons
@onready var _later: IconButton = $Center/Card/Front/Panel/Col/Buttons/Later
@onready var _next: IconButton = $Center/Card/Front/Panel/Col/Buttons/Next

## The panels of this mechanic open and close the same way.
static func pop_in(card: Control) -> void:
	card.modulate.a = 0.0
	card.pivot_offset = card.size * 0.5
	card.scale = Vector2(0.97, 0.97)
	var tw := card.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(card, "modulate:a", 1.0, 0.16)
	tw.tween_property(card, "scale", Vector2.ONE, 0.16)

static func pop_out(card: Control, layer: Node) -> void:
	TooltipManager.hide_tip()
	var tw := card.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
	tw.tween_property(card, "modulate:a", 0.0, 0.1)
	tw.tween_callback(layer.queue_free)

## The excavation card on screen (not one already closing), or null.
static func current(tree: SceneTree) -> StoryDialog:
	for n in tree.get_nodes_in_group(&"story_dialog"):
		var d := n as StoryDialog
		if d != null and is_instance_valid(d) and not d._closing:
			return d
	return null

## True while an excavation card is open: the globe leaves Space / Enter / WASD
## to it (playtest 16.11: each Enter on the site opened another card on top).
static func is_open(tree: SceneTree) -> bool:
	return current(tree) != null

static func open(host: Node, site_id: String) -> void:
	var s := Excavations.find_site(site_id)
	if s == null:
		return
	# only one card at a time (playtest 16.11): asking for the one on screen
	# closes it; asking for another site swaps it in
	var cur := current(host.get_tree())
	if cur != null:
		var same := cur.site == s
		cur._close()
		if same:
			AudioManager.play("click")
			return
	NewsFeed.clear_message("excavation_ready_" + site_id)   # its "ready" card has done its job
	# the camera goes to the site and closes in, so the player sees where it is (10.11)
	var loc := Excavations._site_loc(site_id)
	if not loc.is_empty() and host.has_method("focus_news_location"):
		host.call("focus_news_location", loc)
	var layer := CanvasLayer.new()
	layer.layer = LAYER
	host.get_tree().root.add_child(layer)
	var d := (load(SCENE_PATH) as PackedScene).instantiate() as StoryDialog
	d.site = s
	layer.add_child(d)
	AudioManager.play("click")

func _ready() -> void:
	($Center/Card as Control).add_to_group(&"tutorial_passthrough")   # the tutorial never blocks it
	add_to_group(&"story_dialog")   # story scenes wait until it is closed
	_later.label_text = Narrative.ui("button.later")
	($Center/Card/Front/Panel/Col/Details/ReturnsRow/Key as Label).text = Narrative.ui("dig.returns_at_least")
	_later.pressed.connect(_close)
	_next.pressed.connect(_on_next)
	# what the button's step would bring stands in its tip, not in the card
	_next.mouse_entered.connect(func() -> void:
		if _next_tip != "":
			TooltipManager.show_tip(_next.label_text.capitalize(), _next_tip))
	_next.mouse_exited.connect(func() -> void: TooltipManager.hide_tip())
	_hero.caption = _counter_text()
	_hero.title = site.display_name.to_upper()
	($Center/Card/Front/Panel as Control).gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			_skip_typing())
	ProgressFill.attach(_time_box, UIStyle.color(&"accent"), _dig_progress, true)
	match Excavations.stage(site):
		Excavations.Stage.DIGGING:
			_show_digging()
		Excavations.Stage.READY:
			_play(Page.RETURN, ExcavationSiteDef.ENTRY_RETURN)
		_:
			_show_site()
	pop_in.call_deferred(_card)

func _process(_delta: float) -> void:
	if _page != Page.DIGGING:
		return
	if Excavations.stage(site) == Excavations.Stage.READY:
		_time.text = Narrative.ui("button.ready")
		_next.label_text = Narrative.ui("button.continue")
	else:
		_time.text = Excavations.time_text(Excavations.time_left(site))

func _unhandled_input(event: InputEvent) -> void:
	if PadScheme.chord_held:
		return
	if event is InputEventJoypadButton and (event as InputEventJoypadButton).pressed:
		var jb := event as InputEventJoypadButton
		match jb.button_index:
			JOY_BUTTON_A:
				get_viewport().set_input_as_handled()
				if _typing != null:
					_skip_typing()
				elif _next.visible and not _next.disabled:
					_on_next()
				return
			JOY_BUTTON_B:
				get_viewport().set_input_as_handled()
				if _page != Page.RETURN:   # the dig is paid: its story plays out
					AudioManager.play("click")
					_close()
				return
			JOY_BUTTON_Y:
				get_viewport().set_input_as_handled()
				AudioManager.play("click")
				Narrative.open_log()
				return
	if not (event is InputEventKey and event.pressed):
		return
	match (event as InputEventKey).keycode:
		KEY_SPACE, KEY_ENTER:
			get_viewport().set_input_as_handled()
			if _typing != null:
				_skip_typing()
			elif _next.visible and not _next.disabled:
				_on_next()
		KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			if _page != Page.RETURN:   # the dig is paid: its story plays out
				_close()

## Where the pad's focus lands when the card opens (LeftPanel): the main step
## (EXCAVATE / CONTINUE …), else the first answer, else LATER.
func pad_default_focus() -> Control:
	if _next.is_visible_in_tree() and not _next.disabled:
		return _next
	for c in _choices.get_children():
		if c is BaseButton and (c as Control).is_visible_in_tree():
			return c
	return _later if _later.is_visible_in_tree() else null

func _dig_progress() -> float:
	return 1.0 - Excavations.time_left(site) / maxf(Excavations.dig_length(site), 1.0)

## "Excavation  //  VESYN 2 / 5", the hero's caption.
func _counter_text() -> String:
	var w := Excavations.world_of_site(site.site_id)
	var world := w.planet() if w != null else null
	var at := w.sites.find(site) + 1 if w != null else 1
	var total := w.sites.size() if w != null else 1
	return Narrative.ui("dig.counter", {"world": world.planet_name.to_upper() if world != null else "", "step": at, "total": total})

var _closing := false

func _close() -> void:
	if _closing:
		return
	_closing = true
	set_process_unhandled_input(false)
	_clear_choices()
	pop_out(_card, get_parent())

## Types `text` into the body; the buttons and choices fade in when it's done.
func _type(text: String) -> void:
	_body.text = text
	_body.visible_characters = 0
	_buttons.modulate.a = 0.0
	_choices.modulate.a = 0.0
	if _typing != null:
		_typing.kill()
	var chars := _body.get_total_character_count()
	_typing = create_tween()
	_typing.tween_property(_body, "visible_characters", chars, chars / TYPE_CPS)
	_typing.tween_callback(_done_typing)

func _skip_typing() -> void:
	if _typing != null:
		_typing.kill()
		_done_typing()

func _done_typing() -> void:
	_typing = null
	_body.visible_characters = -1
	_reveal(_buttons)
	_reveal(_choices)

func _reveal(c: Control) -> void:
	create_tween().tween_property(c, "modulate:a", 1.0, 0.18)

## Behind the panel, large: the portrait of who's speaking; the scene's icon
## when no one is, or when they have no portrait yet (no placeholder box).
func _show_face(who: CompanionDef) -> void:
	var was: Texture2D = _portrait.texture if _portrait.visible else null
	var tex: Texture2D = who.portrait if who != null else null
	_portrait.visible = tex != null
	_scene_icon.visible = tex == null
	if tex != null:
		_portrait.texture = tex
		if was != _portrait.texture:
			_portrait.modulate.a = 0.0
			_reveal(_portrait)

func _on_next() -> void:
	if _typing != null:   # the first press finishes the line
		_skip_typing()
		return
	match _page:
		Page.SITE:
			AudioManager.play("click")
			_play(Page.OPENING, ExcavationSiteDef.ENTRY_OPENING)
		Page.OPENING, Page.RETURN:
			_mgr.advance()
		Page.PAY:
			if Excavations.start(site):
				AudioManager.play("building_done")
				_show_digging()
			else:
				AudioManager.play("error")
		Page.DIGGING:
			if Excavations.stage(site) == Excavations.Stage.READY:
				_play(Page.RETURN, ExcavationSiteDef.ENTRY_RETURN)
			else:
				_close()
		Page.END:
			_close()

## The site's name and teaser, nothing to pay yet.
func _show_site() -> void:
	_page = Page.SITE
	_next_tip = ""
	_show_face(null)
	_body.text = Narrative.csv_text(Narrative.SCENES_CSV, "dig." + site.site_id + ".teaser")
	_next.label_text = Narrative.ui("button.investigate")
	var why := ""
	var w := Excavations.world_of_site(site.site_id)
	if w == null or Excavations.next_site(w) != site:
		why = Narrative.ui("dig.previous_required")
	_next.disabled = why != ""
	_block.text = why
	_block.visible = why != ""

func _play(page: Page, entry: String) -> void:
	_page = page
	_next_tip = ""
	_block.visible = false
	_time_box.visible = false
	_details.visible = false
	_rewards.visible = false
	_later.visible = page == Page.OPENING   # nothing is paid yet
	_next.counter_items = PackedStringArray()
	_next.label_text = Narrative.ui("button.continue")
	_next.disabled = false
	_next.visible = true
	_mgr = VSMManager.new()
	_mgr.dialogue_shown.connect(_on_line)
	_mgr.choices_shown.connect(_on_choices)
	_mgr.story_finished.connect(_on_finished)
	_mgr.start(site.story, entry)

func _on_line(speaker: String, _graph_text: String) -> void:
	var line := _mgr._current as VSMDialogueNodeData
	if line == null:
		return
	var row := Narrative.excavation_entry(site.site_id, "line.%d" % line.id)
	speaker = String(row.get("speaker", speaker))
	var dialogue := Narrative.story_line(String(row.get("line_id", "")), speaker, GameState.active_advisor)
	var text := String(dialogue[1])
	speaker = Narrative.voice(String(dialogue[0]))
	Narrative.log_line(site.site_id, speaker, text)   # the Narrative Log has the digs' stories too
	_clear_choices()
	_show_face(_companion_named(speaker))
	_speaker.visible = speaker != "Narrator"
	_speaker.text = speaker
	_next.visible = true
	_type(text)
	# the choices stand under the line they answer: no "continue" in between
	if _visible_exits(line) > 1:
		_mgr.advance()

func _visible_exits(line: VSMDialogueNodeData) -> int:
	var n := 0
	for e: VSMExitLink in line.exits:
		if e.is_visible(_mgr.blackboard):
			n += 1
	return n

func _on_choices(texts: Array[String]) -> void:
	_clear_choices()
	_next.visible = false
	for i in texts.size():
		var exit := _exit_at(i)
		var line := _mgr._current as VSMDialogueNodeData
		var row := Narrative.excavation_entry(site.site_id, "choice.%d.%d" % [line.id, line.exits.find(exit)]) \
			if line != null and exit != null else {}
		var label := Narrative.localized_field(row, "text_en", "text_tr")
		var b := IconButton.create(label, "confirm", IconButton.Variant.DEFAULT)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # stacked down the left
		_explain_choice(b, exit, String(row.get("tooltip_id", "")))
		var at := i
		b.pressed.connect(func() -> void:
			if _typing != null:
				_skip_typing()
				return
			AudioManager.play("click")
			TooltipManager.hide_anchored_tip(b)
			Narrative.log_line(site.site_id, "Player", label, "choice")
			_mgr.choose(at))
		_choices.add_child(b)

## The exit behind the i-th choice shown (the manager's visible exits, or its
## sub-graph's while one runs).
func _exit_at(i: int) -> VSMExitLink:
	var m = _mgr
	while m.get("_sub_mgr") != null:
		m = m.get("_sub_mgr")
	var exits: Array = m.get("_visible_exits") if m.get("_visible_exits") != null else []
	return exits[i] as VSMExitLink if i < exits.size() else null

## A choice shows what it gives (icon amounts on the button) and, in its tip,
## that later stories remember it, so a choice reads as a choice.
func _explain_choice(b: IconButton, exit: VSMExitLink, tooltip_id: String) -> void:
	if exit == null:
		return
	var gives := {}
	var remembered := false
	for a in exit.actions:
		if a is StoryGrant:
			for id: String in (a as StoryGrant).resources:
				gives[id] = float(gives.get(id, 0.0)) + float((a as StoryGrant).resources[id])
		elif a is StorySetFlag or a is StoryJoinCompanion:
			remembered = true
	var lines: Array[String] = []
	if not tooltip_id.is_empty():
		var tokens := {}
		for id: String in gives:
			var mult := Balance.cfg.excavation_reward_mult
			var base := float(site.reward.get(id, 0.0))
			tokens[id + "_reward"] = Economy.fmt(roundf((base + float(gives[id])) * mult) - roundf(base * mult))
		var tip := Narrative.csv_text(Narrative.TOOLTIPS_CSV, tooltip_id, tokens)
		if not tip.is_empty():
			lines.append(tip)
	elif not gives.is_empty():
		lines.append(Narrative.ui("dig.extra_reward"))
	if remembered and tooltip_id.is_empty():
		lines.append(Narrative.ui("dig.remember_choice"))
	if lines.is_empty():
		return
	b.mouse_entered.connect(func() -> void:
		TooltipManager.set_focus_anchor(b)
		TooltipManager.show_tip(b.label_text, "\n\n".join(lines)))
	b.mouse_exited.connect(func() -> void: TooltipManager.hide_anchored_tip(b))

func _clear_choices() -> void:
	for c: Control in _choices.get_children():
		TooltipManager.hide_anchored_tip(c)
		_choices.remove_child(c)
		c.queue_free()

func _on_finished(_exit_name: String) -> void:
	_clear_choices()
	if _page == Page.OPENING:
		_show_pay()
	else:
		_show_end()

## The opening's last line stays; the price on the button, and in its tip how
## long it takes, what it returns at least and what a City's reach does (the
## card keeps only why it can't start yet).
func _show_pay() -> void:
	_page = Page.PAY
	_later.visible = true
	_next.visible = true
	_details.visible = false
	_next.label_text = Narrative.ui("button.excavate")
	var cost := Excavations.cost_of(site)
	var items := PackedStringArray()
	for id: String in cost:
		items.append("%s:%s" % [id, Economy.fmt(float(cost[id]))])
	_next.counter_items = items
	var why := Excavations.start_block(site)
	_next.disabled = why != ""
	_block.text = (_missing_bb() if Economy.cost_block(cost) != "" else why) if why != "" else ""
	_block.visible = why != ""
	# the tip: time, returns, and (playtest 07.11) what a City's reach does
	var near := Excavations.city_near(site)
	var pct_t := int(round((1.0 - Excavations.CITY_TIME_MULT) * 100.0))
	var pct_c := int(round((1.0 - Excavations.CITY_COST_MULT) * 100.0))
	var dim := UIStyle.hex(&"text_subtle")
	var tip: Array[String] = [
		"[color=#%s]%s[/color]  %s" % [dim, Narrative.ui("dig.duration"), Excavations.time_text(Excavations.duration_of(site))],
		# what it returns stays a surprise until the crews are back (playtest 12.11)
		"[color=#%s]%s[/color]" % [dim, Narrative.tooltip("dig.returns")]]
	if near != null:
		tip.append("[color=#%s]%s[/color]" % [UIStyle.hex(&"good"), Narrative.tooltip("dig.reach",
			{"city": near.shown_name(), "time": pct_t, "cost": pct_c})])
	else:
		tip.append("[color=#%s]%s[/color]" % [dim, Narrative.tooltip("dig.near_city", {"time": pct_t, "cost": pct_c})])
	_next_tip = "\n".join(tip)

func _show_digging() -> void:
	_page = Page.DIGGING
	_next_tip = ""
	_show_face(null)
	_speaker.visible = false
	_block.visible = false
	_details.visible = false
	_rewards.visible = false
	_later.visible = false
	_body.text = Narrative.ui("dig.work_in_progress")
	_time_box.visible = true
	_time.text = Excavations.time_text(Excavations.time_left(site))
	_next.counter_items = PackedStringArray()
	_next.label_text = Narrative.ui("button.close")
	_next.visible = true
	_next.disabled = false

## What it paid, and the companion with their bonus if one joined.
func _show_end() -> void:
	_page = Page.END
	_next_tip = ""
	var result := Excavations.finish(site, _mgr.blackboard)
	_rewards.text = _amounts_bb(result["grants"])
	_rewards.visible = not (result["grants"] as Dictionary).is_empty()
	_rewards.modulate.a = 0.0
	_reveal(_rewards)
	_speaker.visible = false
	_next.visible = true
	_next.label_text = Narrative.ui("button.done")
	var who: CompanionDef = result["companion"]
	if who != null:
		AudioManager.play("achievement")
		_show_face(who)
		_hero.title = "%s JOINS YOU" % who.display_name.to_upper()
		_speaker.text = who.role
		_speaker.visible = true
		_type("%s\n\n%s" % [who.bonus_bb(13), who.bio])
	else:
		AudioManager.play("building_done")

## What the player is short of, as red icon amounts.
func _missing_bb() -> String:
	var bad := UIStyle.color(&"bad")
	var parts: Array[String] = []
	var cost := Excavations.cost_of(site)
	for id: String in cost:
		var short := float(cost[id]) - Economy.payable_amount(id)
		if short > 0.0:
			parts.append("%s %s" % [UIIcons.bb(id, 13, bad), Economy.fmt(short)])
	return Narrative.ui("economy.need", {"amounts": "   ".join(parts)})

func _amounts_bb(amounts: Dictionary) -> String:
	var parts: Array[String] = []
	for id: String in amounts:
		var c := Economy.color_of(id)
		parts.append("%s [color=#%s]+%s[/color]" % [UIIcons.bb(id, 15, c), c.to_html(false), Economy.fmt(float(amounts[id]))])
	return "   ".join(parts)

## The speaker's portrait, if they are a companion: VSM talkers use display names.
func _companion_named(speaker: String) -> CompanionDef:
	for c: CompanionDef in CompanionDef.all():
		if c.display_name == speaker:
			return c
	return null
