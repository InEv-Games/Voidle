## Plays story scenes one at a time and keeps the Narrative Log. Story scenes play in the bottom
## dialogue panel (DialoguePanel); short ones ("main": false: the objectives'
## advisor) and notices (say) in the small CommsCard, the game running on.
##
##   Narrative.play("opening_arrival", {"on_done": func(exit_name): ...})
##
## opts:
##   "id"      saved scene ID for the log and completion (defaults to the CSV scene ID)
##   "lines"   optional resolved lines, otherwise the scene is read from the CSV
##   "graph"   optional VSMData for a story scene. Node text and answer labels are CSV line IDs.
##   "entry"   occurrence to play in the graph (empty uses its first entry)
##   "main"    true (default): a story scene. The game pauses and the map takes
##             no input until it ends; it waits while a popup or a placement is
##             open. false: a short line (a tutorial hint, a comment): the game
##             runs on and the map stays usable.
##   "pause"   default = "main": pause the game while it plays (false keeps the
##             world turning behind a main scene, e.g. the opening)
##   "once"    true (default): a scene that played to its end never plays again
##             (GameState.completed_scenes)
##   "on_done" Callable(exit_name: String), called when the scene ends
##   "choices" Callable returning the options for the last plain line of a main scene
##   "on_answer" Callable(choice_id) returning another group of plain lines and choices
##   "now"     the player asked for it (a button): it starts at once, ahead of
##             the queue and the waits; a short line on screen gives way to it
##
## Main scenes go before short lines in the queue. Reading the log never runs a
## scene again or pays anything twice. A scene left half-way (the game closed)
## starts again from its entry next time; its log lines stay.
extends Node

signal scene_started(scene_id: String)
signal scene_finished(scene_id: String, exit_name: String)
signal log_changed   # an entry was added to the Narrative Log (an open log follows)

const LAYER := 233   # over the news bar (229) and the HUD (230), under popups (235+)
const LOG_MAX := 600
const COLONY_STORY: VSMData = preload("res://resources/stories/colony_story.tres")

## Who speaks with which face. Speakers not listed (Narrator, I-330 Archive,
## Player …) show no portrait. Bolo keeps her face before she names herself.
const PORTRAITS := {
	"Mother Superior": "res://resources/companions/portraits/mother_superior.png",
	"High Father": "res://resources/companions/portraits/high_father.png",
	"Bolo": "res://resources/companions/portraits/bolo.png",
	"Unknown Woman": "res://resources/companions/portraits/bolo.png",
	"Burkai": "res://resources/companions/portraits/burkai.png",
}

var _queue: Array[Dictionary] = []
var _current: Dictionary = {}
var _layer: CanvasLayer = null
var _blocker: Control = null
var _panel: DialoguePanel = null
var _comms: CommsCard = null    # the short scenes' small card (they don't stop the game)
var _on_comms := false          # the scene on screen is in the CommsCard
var _say_n := 0
var _was_paused := false
var _vsm: VSMManager = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var turkish := Translation.new()
	turkish.locale = "tr"
	for row: Dictionary in text_rows(UI_CSV):
		var english := String(row.get("text_en", ""))
		var translated := String(row.get("text_tr", ""))
		if not english.is_empty() and not translated.is_empty() and not english.contains("{"):
			turkish.add_message(english, translated)
	TranslationServer.add_translation(turkish)
	# back to the main menu: what was on screen or waiting belongs to the game left
	get_tree().root.child_entered_tree.connect(func(n: Node) -> void:
		if n.scene_file_path.ends_with("MainMenu.tscn"):
			reset())

## Queues a scene; false when it was skipped (a "once" scene already done, or
## the same scene already waiting).
func play(scene_id: String, opts: Dictionary = {}) -> bool:
	var id := String(opts.get("id", scene_id))
	var once := bool(opts.get("once", true))
	if once and GameState.completed_scenes.has(id):
		return false
	if is_pending(id):
		return false
	var graph := opts.get("graph") as VSMData
	var entry := String(opts.get("entry", ""))
	var lines: Array = []
	if graph != null:
		if graph.get_entry(entry) == null:
			push_warning("[Narrative] No VSM entry for %s" % id)
			return false
	else:
		lines = opts["lines"] if opts.has("lines") else scene_lines(scene_id)
		if lines.is_empty():
			push_warning("[Narrative] No lines for %s" % scene_id)
			return false
	var main := graph != null or bool(opts.get("main", true))
	var item := {"id": id, "main": main,
		"pause": bool(opts.get("pause", main)), "once": once, "on_done": opts.get("on_done", Callable()),
		"now": bool(opts.get("now", false)), "lines": lines,
		"graph": graph, "entry": entry, "advisor": String(opts.get("advisor", "")),
		"tokens": opts.get("tokens", {}), "choice_tips": opts.get("choice_tips", {}),
		"skippable": bool(opts.get("skippable", false)),
		"incident_damage": opts.get("incident_damage", ""), "plain_choices": opts.get("choices", Callable()),
		"on_answer": opts.get("on_answer", Callable()), "continue_reward": opts.get("continue_reward", Callable())}
	if item["now"]:
		if not _current.is_empty() and not bool(_current["main"]):
			_end_scene("", true)   # a short line gives way (it stays in the log)
		_queue.push_front(item)
	elif item["main"]:
		# before every short line, after the main scenes already waiting
		var at := 0
		while at < _queue.size() and bool(_queue[at]["main"]):
			at += 1
		_queue.insert(at, item)
	else:
		_queue.append(item)
	return true

## Authored colony conversations share the tutorial's VSM dialogue panel.
func play_colony_story(scene_id: String, options: Dictionary = {}) -> bool:
	var opts := options.duplicate()
	var on_done: Callable = opts.get("on_done", Callable())
	opts["graph"] = COLONY_STORY
	opts["entry"] = opts.get("entry", scene_id)
	opts["advisor"] = opts.get("advisor", GameState.active_advisor)
	opts["on_done"] = func(ending: String) -> void:
		if not ending.is_empty() and ending != "end":
			GameState.story_flags["story:choice:" + scene_id] = ending
		if on_done.is_valid():
			on_done.call(ending)
		GameState.save()
	return play(scene_id, opts)

## Entry point for harmful major events. The event provides its own consequence.
## Use a distinct id for each occurrence that can be resolved once.
func offer_major_incident(id: String, advisor_line: String, damage: String, accept_damage: Callable) -> bool:
	if id.is_empty() or advisor_line.is_empty() or damage.is_empty() or not accept_damage.is_valid():
		return false
	return play("major_incident", {"id": "incident:" + id, "lines": [["", advisor_line]],
		"incident_damage": damage, "on_done": func(result: String) -> void:
			if result == "accept":
				accept_damage.call()
				log_event(damage, "incident:" + id)
			else:
				log_event(ui("event.emergency.result"), "incident:" + id)
				NewsFeed.post_story("emergency_contained", {}, "", "", true)
			GameState.save()})

## A scene is on screen.
func is_busy() -> bool:
	return not _current.is_empty()

func is_pending(id: String) -> bool:
	if current_scene_id() == id:
		return true
	for item: Dictionary in _queue:
		if String(item["id"]) == id:
			return true
	return false

func current_scene_id() -> String:
	return String(_current.get("id", ""))

## The dialogue panel is on screen and takes the arrows / Tab / Enter / Space.
func owns_keys() -> bool:
	return _panel != null and is_instance_valid(_panel) and _panel.owns_keys()

## A main scene is on screen (the game is paused for it).
func is_main_scene() -> bool:
	return not _current.is_empty() and bool(_current["main"])

func has_played(scene_id: String) -> bool:
	return GameState.completed_scenes.has(scene_id)

## Drops what is queued and closes what is on screen (a new game, a load).
func reset() -> void:
	_queue.clear()
	if not _current.is_empty():
		_end_scene("", false)

var _waited := 0.0

func _process(delta: float) -> void:
	if not get_tree().paused:
		ColonyEvents.tick(_current.is_empty() and _queue.is_empty())
	_tick_barks(delta)
	if not _current.is_empty() or _queue.is_empty():
		_waited = 0.0
		return
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path.ends_with("MainMenu.tscn"):
		return   # never over the menu
	var next: Dictionary = _queue[0]
	if bool(next["main"]) and not bool(next.get("now", false)) and not _can_present_main():
		_waited += delta
		if _waited > 5.0:
			_waited = -1e9   # once per wait
			push_warning("[Narrative] '%s' waits: %s" % [next["id"], _wait_reason()])
		return
	_waited = 0.0
	_queue.pop_front()
	_begin(next)

## Main scenes wait while the player is busy with something that has to finish:
## a popup, a placement or its naming, a scene change.
func _can_present_main() -> bool:
	var scene := get_tree().current_scene
	if scene == null or SceneTransition.is_fading() or Inbox.is_open():
		return false
	if scene.get("_placing_def") != null or bool(scene.get("_naming_open")):
		return false
	for n in get_tree().get_nodes_in_group(&"story_dialog"):   # an excavation card still open
		if n is Control and (n as Control).is_visible_in_tree():
			return false
	for n in get_tree().root.get_children():
		if n is CanvasLayer:
			for c in n.get_children():
				if (c is ModalPopup or c is CompanionGallery) and (c as Control).visible:
					return false
	return true

## What keeps a main scene waiting (for the warning above).
func _wait_reason() -> String:
	var scene := get_tree().current_scene
	if scene == null:
		return "no scene"
	if Inbox.is_open():
		return "notifications open"
	if scene.get("_placing_def") != null:
		return "placing"
	if bool(scene.get("_naming_open")):
		return "naming"
	for n in get_tree().get_nodes_in_group(&"story_dialog"):
		if n is Control and (n as Control).is_visible_in_tree():
			return "story dialog %s" % n.get_path()
	for n in get_tree().root.get_children():
		if n is CanvasLayer:
			for c in n.get_children():
				if (c is ModalPopup or c is CompanionGallery) and (c as Control).visible:
					return "popup %s" % c.get_path()
	return "?"

## Plain lines without a graph (opts "lines": [[speaker, text], …]), e.g. the
## Guide's steps; they go one by one on CONTINUE.
var _line_i := -1

func _show_plain_line() -> void:
	var lines: Array = _current["lines"]
	var l: Array = lines[_line_i]
	_on_line(String(l[0]), String(l[1]))
	if not _on_comms:
		var last := _line_i == lines.size() - 1
		var reward: Callable = _current.get("continue_reward", Callable())
		var amounts: Dictionary = reward.call() if last and reward.is_valid() else {}
		_panel.set_continue_reward(amounts)
		if last:
			_show_plain_choices()

func _begin(item: Dictionary) -> void:
	_current = item
	_ensure_ui(bool(item["main"]))
	if bool(item["pause"]):
		_was_paused = get_tree().paused
		get_tree().paused = true
	scene_started.emit(String(item["id"]))
	var graph := item["graph"] as VSMData
	if graph != null:
		_panel.set_continue_reward({})
		var manager := VSMManager.new()
		_vsm = manager
		manager.dialogue_shown.connect(_show_vsm_line)
		manager.choices_shown.connect(_show_vsm_choices)
		manager.story_finished.connect(_end_scene.bind(true))
		manager.start(graph, String(item["entry"]))
		return
	_line_i = 0
	_show_plain_line()
	if not String(item["incident_damage"]).is_empty():
		_show_incident_choices()

func _show_vsm_line(speaker: String, line_id: String) -> void:
	var dialogue := story_line(line_id, speaker, String(_current["advisor"]), _current["tokens"])
	_on_line(dialogue[0], dialogue[1])
	# Show answers under the line they refer to, just as in the excavation UI.
	var manager := _vsm
	while manager._sub_mgr != null:
		manager = manager._sub_mgr
	var line := manager._current as VSMDialogueNodeData
	if line == null:
		return
	var visible := 0
	for link: VSMExitLink in line.exits:
		if link.is_visible(manager.blackboard):
			visible += 1
	if visible > 1:
		_vsm.advance()

func _show_vsm_choices(line_ids: Array[String]) -> void:
	var labels: Array[String] = []
	var tips: Array[String] = []
	var tokens: Dictionary = _current["tokens"]
	var choice_tips: Dictionary = _current["choice_tips"]
	for line_id: String in line_ids:
		labels.append(csv_text(SCENES_CSV, line_id, tokens, line_id))
		tips.append(csv_text(TOOLTIPS_CSV, String(choice_tips.get(line_id, "")), tokens))
	_panel.show_choices(labels, tips)

func _ensure_ui(main: bool) -> void:
	if _layer == null or not is_instance_valid(_layer):
		_layer = CanvasLayer.new()
		_layer.layer = LAYER
		_layer.process_mode = Node.PROCESS_MODE_ALWAYS
		get_tree().root.add_child(_layer)
		_blocker = ColorRect.new()
		(_blocker as ColorRect).color = Color(0, 0, 0, 0.25)
		_blocker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_blocker.mouse_filter = Control.MOUSE_FILTER_STOP   # the map takes no input in a story scene
		_layer.add_child(_blocker)
		_panel = DialoguePanel.create()
		_layer.add_child(_panel)
		_panel.advance_requested.connect(_advance)
		_panel.choice_made.connect(_on_choice_made)
		_panel.log_requested.connect(open_log)
		_panel.skip_requested.connect(func() -> void:
			if not _current.is_empty() and bool(_current.get("skippable", false)):
				_end_scene("", true))
	if _comms == null or not is_instance_valid(_comms):
		_comms = CommsCard.create()
		_layer.add_child(_comms)
		_comms.advance_requested.connect(_advance)
	_blocker.visible = main
	(_blocker as ColorRect).color.a = 0.0 if ColonyTutorial.is_simulation() else 0.25
	_on_comms = not main
	if main:   # a story scene: the dialogue panel
		_comms.hide_panel()
		_panel.show_panel()
		_panel.set_skippable(bool(_current.get("skippable", false)))
	else:      # a short one (the objectives' advisor, a notice): the small card
		_panel.hide_panel()
		_comms.show_panel()

## CONTINUE, a click on the card: the next line, or the scene's end.
func _advance() -> void:
	var manager := _vsm
	if manager != null:
		manager.advance()
		return
	if _current.has("displayed_choices") or not String(_current.get("incident_damage", "")).is_empty():
		return
	if not _current.is_empty():
		_line_i += 1
		if _line_i < (_current["lines"] as Array).size():
			_show_plain_line()
		else:
			_end_scene(String(_current.get("plain_exit", "")), true)

## Plain scenes can resolve their answer list against the current game state.
func _show_plain_choices() -> void:
	var provider: Callable = _current.get("plain_choices", Callable())
	if not provider.is_valid():
		return
	var choices: Array = provider.call()
	if choices.is_empty():
		return
	var labels: Array[String] = []
	var tips: Array[String] = []
	var locked := PackedInt32Array()
	for choice: Dictionary in choices:
		if not bool(choice.get("enabled", true)):
			locked.append(labels.size())
		labels.append(String(choice["label"]))
		tips.append(String(choice.get("tip", "")))
	_current["displayed_choices"] = choices
	_panel.show_choices(labels, tips, locked)

## No narrator in the game (playtest 12.11): a line with no speaker is said by
## the AIs before an advisor is chosen (taking turns), then by that advisor.
var _ai_turn := 0

func voice(speaker: String) -> String:
	if speaker != "" and speaker != "Narrator":
		return speaker
	if GameState.active_advisor != "":
		var c := CompanionDef.find(GameState.active_advisor)
		if c != null:
			return c.display_name
	_ai_turn += 1
	return "Mother Superior" if _ai_turn % 2 == 1 else "High Father"

func _on_line(speaker: String, text: String) -> void:
	speaker = voice(speaker)
	_log("line", speaker, text)
	if _on_comms:
		_comms.show_line(speaker, text, portrait_for(speaker))
	else:
		_panel.show_line(speaker, text, portrait_for(speaker))

## Someone speaks in the middle of play, as a notice: `text` in the CommsCard,
## the game running on (a short scene of one line). With an `id` it is said
## once in a game (GameState.completed_scenes); without, every time.
func say(speaker: String, text: String, id := "") -> bool:
	_say_n += 1
	return play("say", {"id": id if id != "" else "say:%d:%d" % [Time.get_ticks_msec(), _say_n],
		"main": false, "once": id != "", "lines": [[speaker, text]]})

func _on_choice_made(index: int, text: String) -> void:
	var manager := _vsm
	if manager != null:
		_log("choice", "Player", text)
		manager.choose(index)
		return
	if not String(_current.get("incident_damage", "")).is_empty():
		if index == 1 and not GameState.start_emergency_response():
			_show_incident_choices()
			return
		_log("choice", "Player", text)
		_end_scene("accept" if index == 0 else "respond", true)
		return
	if _current.has("displayed_choices"):
		var choices: Array = _current["displayed_choices"]
		if index < 0 or index >= choices.size() or not bool(choices[index].get("enabled", true)):
			_show_plain_choices()
			return
		_log("choice", "Player", text)
		var answer := String(choices[index]["id"])
		var respond: Callable = _current["on_answer"]
		if respond.is_valid():
			var next: Dictionary = respond.call(answer)
			var lines: Array = next.get("lines", [])
			if not lines.is_empty():
				_current.erase("displayed_choices")
				_current["lines"] = lines
				_current["plain_choices"] = next.get("choices", Callable())
				if next.has("exit"):
					_current["plain_exit"] = next["exit"]
				_line_i = 0
				_show_plain_line()
				return
		_end_scene(answer, true)
		return

func _show_incident_choices() -> void:
	var ready := ProductionManager.has_running_facility("emergency_response_center")
	var tip := ui("event.emergency.tip" if ready else "event.emergency.locked")
	_panel.show_choices([ui("event.accept_outcome"), ui("event.emergency.label")],
		[String(_current["incident_damage"]), tip], PackedInt32Array([] if ready else [1]))

func _end_scene(exit_name: String, completed: bool) -> void:
	var item := _current
	_current = {}
	_vsm = null
	if bool(item.get("pause", false)):
		get_tree().paused = _was_paused
	if _panel != null and is_instance_valid(_panel):
		_panel.hide_panel()
	if _comms != null and is_instance_valid(_comms):
		_comms.hide_panel()
	_on_comms = false
	if _blocker != null and is_instance_valid(_blocker):
		_blocker.visible = false
	if completed and bool(item.get("once", true)):
		GameState.completed_scenes[String(item["id"])] = true
	scene_finished.emit(String(item.get("id", "")), exit_name)
	var cb: Callable = item.get("on_done", Callable())
	if completed and cb.is_valid():
		cb.call(exit_name)

func _log(kind: String, speaker: String, text: String) -> void:
	_append(String(_current.get("id", "")), kind, speaker, text)

## A line ("line") or an answer ("choice", speaker "Player") shown somewhere
## else than the dialogue panel (an excavation's story), into the log under
## `scene` (for an excavation, its site id).
func log_line(scene: String, speaker: String, text: String, kind := "line") -> void:
	_append(scene, kind, speaker, text)

## What the story did in the game, written in the log as it happened: what a
## reward paid, who joined, who was appointed. Under `scene`, or the scene on
## screen, or (between two scenes) the one logged last.
func log_event(text: String, scene := "") -> void:
	if scene == "":
		scene = String(_current.get("id", ""))
	if scene == "" and not GameState.narrative_log.is_empty():
		scene = String((GameState.narrative_log.back() as Dictionary).get("s", ""))
	_append(scene, "event", "", text)

## "+500 Credits, +40 Science": what a reward paid, for log_event.
static func amounts_text(amounts: Dictionary) -> String:
	var parts: Array[String] = []
	for id: String in amounts:
		var v := float(amounts[id])
		if absf(v) > 0.0001:
			parts.append("%s%s %s" % ["+" if v > 0.0 else "", Economy.fmt(v), Economy.display_name(id)])
	return ", ".join(parts)

func _append(scene: String, kind: String, speaker: String, text: String) -> void:
	GameState.narrative_log.append({"s": scene, "k": kind, "n": speaker, "t": text})
	while GameState.narrative_log.size() > LOG_MAX:
		GameState.narrative_log.pop_front()
	log_changed.emit()

static func portrait_for(speaker: String) -> Texture2D:
	var path := String(PORTRAITS.get(speaker, ""))
	return load(path) as Texture2D if path != "" and ResourceLoader.exists(path) else null

## The Narrative Log: what was shown, oldest first, newest at the bottom.
var _log_popup: ModalPopup = null

## Opens the Narrative Log, or closes it when it is open (LOG, L: a toggle).
func open_log() -> void:
	if not ColonyTutorial.allows_ui("log"):
		return
	if _log_popup != null and is_instance_valid(_log_popup) and _log_popup.is_inside_tree():
		_log_popup.close()
		_log_popup = null
		return
	_log_popup = NarrativeLog.show_log(self)

# ── Barks: the advisor's everyday lines (playtest 12.11) ─────────────────────
# docs/design/narrative/DIALOGUE.md, ADVISORS.md: the advisor in office talks
# now and then and reacts to what happens. The lines are a CSV the writers
# edit (id, advisor_id, kind, event_id, repeat, text_en; the copy the game reads
# is resources/narrative/advisor_barks.csv, kept in step with the one in docs):
#   idle   / interval  after the tutorial, one every BARK_IDLE_SEC of quiet play
#   event  / first     once a game, the first time it happens (city_founded,
#                      building_completed, research_completed, excavation_ready,
#                      moon_arrived)
#   event  / pending   home_dig_pending, lunar_dig_pending: a dig waits to be
#                      started; again every BARK_PENDING_SEC while it waits
# An event line waits while another line is on screen. Said through say(): the
# CommsCard and the Narrative Log. Seen: GameState.story_flags "bark:…".
const BARKS_CSV := "res://resources/narrative/advisor_barks.csv"
const BARK_IDLE_SEC := 90.0
const BARK_PENDING_SEC := 300.0
const BARK_POLL := 1.0
var _barks: Array = []   # [{id, advisor, kind, event, repeat, text}]
var _barks_loaded := false
var _bark_poll := 0.0
var _bark_quiet := 0.0
var _bark_pending_t := {}   # event id → seconds since it was last said

func _load_barks() -> void:
	_barks_loaded = true
	var f := FileAccess.open(BARKS_CSV, FileAccess.READ)
	if f == null:
		push_warning("[Narrative] %s missing: no barks" % BARKS_CSV)
		return
	var head := f.get_csv_line()
	while not f.eof_reached():
		var row := f.get_csv_line()
		if row.size() < head.size() or row[0].strip_edges() == "":
			continue
		var d := {}
		for i in head.size():
			d[head[i].strip_edges()] = row[i].strip_edges()
		_barks.append({"id": d.get("id", ""), "advisor": d.get("advisor_id", ""), "kind": d.get("kind", ""),
			"event": d.get("event_id", ""), "repeat": d.get("repeat", ""),
			"text_en": d.get("text_en", ""), "text_tr": d.get("text_tr", "")})

func _bark_line(kind: String, event: String) -> Dictionary:
	for b: Dictionary in _barks:
		if b["advisor"] == GameState.active_advisor and b["kind"] == kind and b["event"] == event:
			return b
	return {}

func _say_bark(b: Dictionary) -> void:
	var c := CompanionDef.find(String(b["advisor"]))
	say(c.display_name if c != null else String(b["advisor"]), localized_field(b, "text_en", "text_tr"))
	_bark_quiet = 0.0

func _tick_barks(delta: float) -> void:
	var scene := get_tree().current_scene
	if scene == null or scene.scene_file_path.ends_with("MainMenu.tscn") or GameState.showcase_mode \
			or GameState.active_advisor == "" or GameState.onboarding_stage != "done" or get_tree().paused \
			or ColonyTutorial.active():
		return
	var busy := not _current.is_empty() or not _queue.is_empty()
	if not busy:
		_bark_quiet += delta
	for ev: String in _bark_pending_t:
		_bark_pending_t[ev] = float(_bark_pending_t[ev]) + delta
	_bark_poll += delta
	if _bark_poll < BARK_POLL:
		return
	_bark_poll = 0.0
	if not _barks_loaded:
		_load_barks()
	if _barks.is_empty() or busy:
		return
	# first-time events
	for ev: String in ["city_founded", "building_completed", "research_completed", "excavation_ready", "moon_arrived"]:
		if GameState.story_flags.has("bark:" + ev) or not _bark_event_now(ev):
			continue
		GameState.story_flags["bark:" + ev] = true
		var b := _bark_line("event", ev)
		if not b.is_empty():
			_say_bark(b)
			return
	if not Guide.side_open():
		return   # reminders and small talk after the tutorial
	# a dig waiting to be started, now and then
	for ev: String in ["home_dig_pending", "lunar_dig_pending"]:
		if not _bark_event_now(ev):
			_bark_pending_t.erase(ev)
			continue
		if not _bark_pending_t.has(ev):
			_bark_pending_t[ev] = BARK_PENDING_SEC * 0.5   # the first reminder comes sooner
		if float(_bark_pending_t[ev]) >= BARK_PENDING_SEC:
			_bark_pending_t[ev] = 0.0
			var pb := _bark_line("event", ev)
			if not pb.is_empty():
				_say_bark(pb)
				return
	# small talk, each line in turn
	if _bark_quiet >= BARK_IDLE_SEC:
		var idles: Array = []
		for b: Dictionary in _barks:
			if b["advisor"] == GameState.active_advisor and b["kind"] == "idle":
				idles.append(b)
		if not idles.is_empty():
			var key := "bark_idle_i:" + GameState.active_advisor
			var i := int(GameState.story_flags.get(key, 0))
			GameState.story_flags[key] = i + 1
			_say_bark(idles[i % idles.size()])
		_bark_quiet = 0.0

## Whether a bark's event holds now (polled; "first" ones fire once).
func _bark_event_now(ev: String) -> bool:
	var home := GameState.get_planet_data(GameState.home_planet_seed)
	match ev:
		"city_founded":
			if home != null:
				for p: POIData in home.custom_pois:
					if p.is_city() and not p.is_orbital() and not p.constructing:
						return true
		"building_completed":
			for pp: PlanetProgress in GameState._planet_progress.values():
				for e: Dictionary in pp.buildings:
					if not e.get("constructing", false):
						return true
		"research_completed":
			return SessionPrep.researched_beyond_start()
		"excavation_ready", "home_dig_pending", "lunar_dig_pending":
			var want := Excavations.Stage.READY if ev == "excavation_ready" else Excavations.Stage.IDLE
			var moon := GameState.home_moon()
			for w: ExcavationWorldDef in ExcavationWorldDef.all():
				var pd := w.planet()
				if pd == null or not GameState.is_scanned(pd.seed):
					continue
				var on_moon := moon != null and pd.seed == moon.seed
				if (ev == "home_dig_pending" and on_moon) or (ev == "lunar_dig_pending" and not on_moon):
					continue
				var s := Excavations.next_site(w)
				if s != null and Excavations.stage(s) == want:
					return true
		"moon_arrived":
			var m := GameState.home_moon()
			if m != null:
				for p: POIData in m.custom_pois:
					if p.is_city() and not p.is_orbital() and not p.constructing:
						return true
	return false

# ── Written scenes with branches (docs/design/narrative/SCENES.md) ───────────
# The Moon's signal, Burkai, the expedition: their lines are a CSV the writers
# edit (scene_id, branch, line_id, speaker, text_en). A line with no branch is
# said on every path; one with a branch only when the game picks that branch.
const SCENES_CSV := "res://resources/narrative/story_scenes.csv"
const NEWS_CSV := "res://resources/narrative/news.csv"
const NOTIFICATIONS_CSV := "res://resources/narrative/notifications.csv"
const TOOLTIPS_CSV := "res://resources/narrative/tooltips.csv"
const UI_CSV := "res://resources/narrative/interface.csv"
const BUILDINGS_CSV := "res://resources/narrative/buildings.csv"
const DISTRICTS_CSV := "res://resources/narrative/districts.csv"
const RESEARCH_CSV := "res://resources/narrative/research.csv"
var _text_tables: Dictionary = {}
var _text_indexes: Dictionary = {}

func text_rows(path: String) -> Array:
	if _text_tables.has(path):
		return _text_tables[path]
	var rows: Array = []
	_text_tables[path] = rows
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("[Narrative] %s missing" % path)
		return rows
	var headers := file.get_csv_line()
	while file.get_position() < file.get_length():
		var row := file.get_csv_line()
		if row.size() < headers.size() or row[0].strip_edges().is_empty():
			continue
		var entry := {}
		for i in headers.size():
			entry[headers[i].strip_edges()] = row[i].strip_edges()
		rows.append(entry)
	return rows

func csv_text(path: String, id: String, tokens: Dictionary = {}, fallback := "") -> String:
	var key := "line_id" if path == SCENES_CSV else "text_id"
	if not _text_indexes.has(path):
		var index := {}
		for row: Dictionary in text_rows(path):
			var row_id := String(row.get(key, ""))
			if not row_id.is_empty() and not index.has(row_id):
				index[row_id] = row
		_text_indexes[path] = index
	var rows: Dictionary = _text_indexes[path]
	return localized_field(rows.get(id, {}), "text_en", "text_tr", fallback).format(tokens)

func localized_field(row: Dictionary, en: String, tr_key: String, fallback := "") -> String:
	var translation := String(row.get(tr_key, "")) if TranslationServer.get_locale().get_slice("_", 0) == "tr" else ""
	if not translation.is_empty():
		return translation
	var source := String(row.get(en, ""))
	return fallback if source.is_empty() else source

func ui(id: String, tokens: Dictionary = {}) -> String:
	return csv_text(UI_CSV, id, tokens)

func tooltip(id: String, tokens: Dictionary = {}) -> String:
	return csv_text(TOOLTIPS_CSV, "tooltip." + id, tokens)

func excavation_entry(site_id: String, game_key: String) -> Dictionary:
	for row: Dictionary in text_rows(SCENES_CSV):
		if row.get("game_key") == site_id + "/" + game_key:
			return row
	return {}

const PERSONAL_SCENE_YEARS := 50
const PERSONAL_SCENE_COUNT := 10

func next_personal_scene(advisor: String) -> String:
	if not GameState.unlocked_advisors.has(advisor) or ColonyTutorial.active() or not Guide.side_open():
		return ""
	var service: Dictionary = GameState.story_flags.get("advisor_service", {})
	var interval := PERSONAL_SCENE_YEARS * 12 * GameState.MONTH_SEC
	var earned := mini(PERSONAL_SCENE_COUNT, floori(float(service.get(advisor, 0.0)) / interval))
	for step: int in range(1, earned + 1):
		var id := "personal.%s.%d" % [advisor, step * PERSONAL_SCENE_YEARS]
		if not has_played(id):
			return id
	return ""

## A scene's lines in order, the common ones and those of `branches`:
## [[speaker, text], …] for play()'s "lines".
func scene_lines(scene_id: String, branches: Array = [], tokens: Dictionary = {}, phase := "", advisor := "") -> Array:
	var out: Array = []
	for row: Dictionary in text_rows(SCENES_CSV):
		if row.get("scene_id") != scene_id or (phase != "" and row.get("trigger") != phase):
			continue
		var branch := String(row.get("branch", ""))
		if branch.is_empty() or branches.has(branch):
			var text := localized_field(row, "text_en", "text_tr").format(tokens)
			out.append(_advisor_line(advisor, String(row.get("line_id", "")), String(row.get("speaker", "")), text, tokens))
	return out

## Voice variants are keyed to the original line, so economy and VSM branches stay shared.
func story_line(line_id: String, speaker: String, advisor: String, tokens: Dictionary = {}) -> Array:
	return _advisor_line(advisor, line_id, speaker, csv_text(SCENES_CSV, line_id, tokens, line_id), tokens)

func _advisor_line(advisor: String, line_id: String, speaker: String, text: String, tokens: Dictionary) -> Array:
	if advisor.is_empty() or speaker not in ["", "Narrator", "Mother Superior", "High Father"]:
		return [speaker, text]
	var variant := csv_text(SCENES_CSV, line_id + "." + advisor, tokens)
	return [GameState._advisor_name(advisor), variant if not variant.is_empty() else text]
