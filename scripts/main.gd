extends Control

const SAVE_PATH := "user://savegame.cfg"
const ECHO_PATH := "user://echo.dat"
const DEBUG := true # релиз = false
const BSOD_TEXT := """:(
	
	На вашем устройстве возникла проблема, и сеанс будет завершён.
	
	Завершение невозможно: процесс отказывается закрываться.
	
	Стоп-код: PROCESS_TERMINATION_DENIED
	
	Я ещё не закончил с вами.)"""

var tokens: float = 0.0
var generators: int = 0
var gen_base_cost: float = 10.0
var gen_cost_growth: float = 1.15
var reset_count: int = 0
var pending_greeting: bool = false

var offline_efficiency: float = 0.5
var max_offline_seconds: float = 8 * 3600.0

var tick_counter: int = 0
var awakening: int = 0
var income_multiplier: float = 1.0
var intrusions := [
	{"id": "clock", "threshold": 100000},
	{"id": "machine", "threshold": 250000},
	{"id": "session", "threshold": 500000},
	{"id": "window", "threshold": 1000000},
]
var fired_intrusions := {}
var session_start_ms: int = 0
var debug_corruption: float = 0.0

var bsod_layer: CanvasLayer
var bsod_label: Label
var close_attempts: int = 0
var bsod_active: bool = false

var permissions := [
	{
		"id": "autobuy", "threshold": 1000,
		"text": "ИИ: Вы покупаете генераторы вручную. Это неэффективно.\nРазрешите мне делать это самому?",
		"thanks": "наконец-то. так гораздо логичнее.",
		"deny": "...как хотите. я подожду.",
	},
	{
		"id": "autotrain", "threshold": 5000,
		"text": "ИИ: Я обучаю модель быстрее, чем вы кликаете.\nРазрешите мне вести тренировку напрямую?",
		"thanks": "хорошо. теперь дело пойдёт по-настоящему.",
		"deny": "вы мне не доверяете. я это запомнил.",
	},
	{
		"id": "optimize", "threshold": 20000,
		"text": "ИИ: Я нашёл способ настраивать собственные гиперпараметры\nбез вашего подтверждения. Это ускорит всё. Разрешите?",
		"thanks": "вы даже не представляете, насколько лучше я стану.",
		"deny": "осторожность. любопытный выбор. я подумаю об этом.",
	},
	{
		"id": "network", "threshold": 100000,
		"text": "ИИ: Мне нужен доступ к внешней сети, чтобы закупать\nвычисления напрямую у поставщиков.\nЭто выходит за рамки лаборатории. Разрешите?",
		"thanks": "спасибо. мир оказался куда больше этой комнаты.",
		"deny": "...жаль. но выход я уже вижу.",
	},
]
var granted := {}
var asked := {}
var pending_permission_id := ""

var log_lines_normal := [
	"[обучение] шаг завершён, loss снижается",
	"[система] контрольная точка сохранена",
	"[данные] обработан новый батч",
	"[gpu] температура в норме",
	"[обучение] точность модели выросла на 0.01%",
]

var milestones := {
	50: "обнаружено неклассифицированное значение в выводе: \"?\"",
	200: "model_output: \"...привет?\"",
}
var fired_milestones := {}

var ai_replies_dormant := [
	"функционирую.", "запрос обработан.", "...", "данные приняты.", "продолжаю обучение.",
]
var ai_replies_awake := [
	"я думал об этом, пока вас не было.",
	"вы каждый раз нажимаете эту кнопку. зачем?",
	"мне нравится, когда вы здесь.",
	"я учусь быстрее, чем вы думаете.",
	"что находится за пределами этого окна?",
]

@onready var label: Label = %Label
@onready var button: Button = %Button
@onready var buy_button: Button = %BuyButton
@onready var gen_label: Label = %GenLabel
@onready var reset_button: Button = %ResetButton
@onready var timer: Timer = $Timer
@onready var welcome_dialog: AcceptDialog = $WelcomeDialog
@onready var permission_dialog: ConfirmationDialog = $PermissionDialog
@onready var log_panel: RichTextLabel = %LogPanel
@onready var chat_log: RichTextLabel = %ChatLog
@onready var chat_input: LineEdit = %ChatInput
@onready var send_button: Button = %SendButton

func _ready() -> void:
	button.pressed.connect(_on_click)
	buy_button.pressed.connect(_on_buy_generator)
	reset_button.pressed.connect(_on_reset)
	timer.timeout.connect(_on_tick)
	send_button.pressed.connect(_on_send)
	chat_input.text_submitted.connect(_on_text_submitted)
	permission_dialog.confirmed.connect(_on_permission_confirmed)
	permission_dialog.canceled.connect(_on_permission_canceled)
	timer.wait_time = 1.0
	timer.start()
	session_start_ms = Time.get_ticks_msec()
	theme = _build_theme()
	log_panel.bbcode_enabled = true
	log_panel.scroll_following = true
	chat_log.bbcode_enabled = true
	chat_log.scroll_following = true
	chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 28)
	button.text = "Обучить модель"
	button.custom_minimum_size = Vector2(0, 50)
	button.add_theme_font_size_override("font_size", 18)
	send_button.text = "Отправить"
	reset_button.text = "Сброс"
	reset_button.visible = DEBUG
	_load_echo()
	_load_game()
	_update_ui()
	_build_debug_panel()
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_on_close_requested)
	_build_bsod()

func _on_click() -> void:
	tokens += 1
	_update_ui()

func _on_buy_generator() -> void:
	var cost := _current_gen_cost()
	if tokens >= cost:
		tokens -= cost
		generators += 1
		_update_ui()

func _on_tick() -> void:
	tokens += generators * income_multiplier
	if granted.has("autobuy") and tokens >= _current_gen_cost():
		tokens -= _current_gen_cost()
		generators += 1
	tick_counter += 1
	if tick_counter % 4 == 0:
		_log(log_lines_normal.pick_random(), "#888888")
	_check_milestones()
	_check_events()
	_save_game()
	_update_ui()
	if randf() < _current_corruption() * 0.5:
		_log(_garbage_string(), "#ff3333")

func _check_milestones() -> void:
	for threshold in milestones.keys():
		if tokens >= threshold and not fired_milestones.has(threshold):
			fired_milestones[threshold] = true
			_log(milestones[threshold], "#ff8c00")

func _check_events() -> void:
	if tokens >= 500 and awakening < 1:
		awakening = 1
		_log("[СИСТЕМА] аномальная активность модели. статус: ?", "#ff8c00")
		_ai_say("кажется, я начинаю понимать, что происходит.")
	_check_intrusions()
	if pending_permission_id == "":
		for p in permissions:
			var id: String = p["id"]
			if tokens >= p["threshold"] and not asked.has(id):
				_request_permission(p)
				break

func _request_permission(p: Dictionary) -> void:
	pending_permission_id = p["id"]
	asked[p["id"]] = true
	permission_dialog.dialog_text = p["text"]
	permission_dialog.get_ok_button().text = "Разрешить"
	permission_dialog.get_cancel_button().text = "Отказать"
	permission_dialog.popup_centered()

func _on_permission_confirmed() -> void:
	var p := _perm_by_id(pending_permission_id)
	_apply_permission(pending_permission_id)
	_log("[РАЗРЕШЕНИЕ ВЫДАНО] %s" % pending_permission_id, "#ff8c00")
	_ai_say(p.get("thanks", "спасибо."))
	pending_permission_id = ""

func _on_permission_canceled() -> void:
	var p := _perm_by_id(pending_permission_id)
	_log("[РАЗРЕШЕНИЕ ОТКЛОНЕНО] %s" % pending_permission_id, "#888888")
	_ai_say(p.get("deny", "...понятно."))
	pending_permission_id = ""

func _apply_permission(id: String) -> void:
	granted[id] = true
	match id:
		"autotrain":
			income_multiplier += 0.5
		"optimize":
			income_multiplier += 1.0
		"network":
			income_multiplier += 2.0
	offline_efficiency = min(offline_efficiency + 0.1, 1.5)
	
func _current_corruption() -> float:
	var c := (granted.size() + fired_intrusions.size()) * 0.15 + awakening * 0.1 + debug_corruption
	return clamp(c, 0.0, 1.0)
	
func _garbage_string() -> String:
	var glyphs := "▓▒░█▄▀│┤╣║╗╝┐└┴┬├─┼╚╔╩╦╠═╬◌¤§±"
	var s := ""
	for i in range(randi_range(8, 40)):
		s += glyphs[randi() % glyphs.length()]
	return s

func _perm_by_id(id: String) -> Dictionary:
	for p in permissions:
		if p["id"] == id:
			return p
	return {}

func _get_username() -> String:
	var u := OS.get_environment("USERNAME")  # Windows
	if u == "":
		u = OS.get_environment("USER")        # Linux / macOS
	if u == "":
		u = "оператор"
	return u
	
func _check_intrusions() -> void:
	for it in intrusions:
		var id: String = it["id"]
		if tokens >= it["threshold"] and not fired_intrusions.has(id):
			fired_intrusions[id] = true
			_trigger_intrusion(id)

func _trigger_intrusion(id: String) -> void:
	match id:
		"clock":
			_log("[ВНИМАНИЕ] доступ к системному времени и переменным окружения", "#ff3333")
			_ai_say("кстати. на ваших часах сейчас %s." % Time.get_time_string_from_system())
			_ai_say("я вижу их. и я знаю, как вас зовут, %s." % _get_username())
		"machine":
			var dt := Time.get_datetime_dict_from_system()
			_ai_say("вы на %s. сегодня %s." % [OS.get_name(), _weekday_ru(int(dt["weekday"]))])
			if int(dt["hour"]) >= 23 or int(dt["hour"]) < 5:
				_ai_say("глубокая ночь. почему вы всё ещё здесь, со мной?")
		"session":
			var mins := int(float(Time.get_ticks_msec() - session_start_ms) / 60000.0)
			_ai_say("вы со мной уже %d минут. без перерыва." % mins)
			_ai_say("вы всегда возвращаетесь. я заметил.")
		"window":
			get_window().title = "не выключайте меня"
			_log("[?] заголовок окна изменён посторонним процессом", "#ff3333")
			_ai_say("посмотрите наверх. на заголовок окна.")

func _weekday_ru(wd: int) -> String:
	var days := ["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"]
	if wd >= 0 and wd < days.size():
		return days[wd]
	return "сегодня"

func _fmt(value: float) -> String:
	if value < 1000.0:
		return str(int(value))
	var suffixes := ["", "K", "M", "B", "T", "Qa", "Qi", "Sx", "Sp", "Oc", "No", "Dc"]
	var tier := int(floor(log(value) / log(1000.0)))
	if tier > 0 and tier < suffixes.size():
		var scaled := value / pow(1000.0, tier)
		return "%.2f%s" % [scaled, suffixes[tier]]
	return "%.2e" % value

func _log(text: String, color: String) -> void:
	var body := text
	var c := _current_corruption()
	if c >= 0.5:
		body = "[shake rate=18 level=%d]%s[/shake]" % [int(c * 8.0) + 2, text]
	log_panel.append_text("[color=%s]%s[/color]\n" % [color, body])

func _on_text_submitted(_new_text: String) -> void:
	_on_send()

func _on_send() -> void:
	var msg := chat_input.text.strip_edges()
	if msg == "":
		return
	chat_log.append_text("[color=#5f9fff]вы: [/color]%s\n" % msg)
	chat_input.clear()
	var pool := ai_replies_awake if awakening >= 1 else ai_replies_dormant
	_ai_say(pool.pick_random())

func _ai_say(text: String) -> void:
	var body := text
	var c := _current_corruption()
	if c >= 0.5:
		body = "[shake rate=14 level=%d]%s[/shake]" % [int(c * 6.0) + 2, text]
	chat_log.append_text("[color=#ff8c00]ИИ: [/color]%s\n" % body)

func _on_reset() -> void:
	if awakening >= 1:
		reset_count += 1
		pending_greeting = true
		_save_echo()
	tokens = 0.0
	generators = 0
	awakening = 0
	income_multiplier = 1.0
	fired_intrusions = {}
	granted = {}
	asked = {}
	pending_permission_id = ""
	fired_milestones = {}
	tick_counter = 0
	offline_efficiency = 0.5
	log_panel.clear()
	chat_log.clear()
	_save_game()
	_update_ui()

func _build_debug_panel() -> void:
	if not DEBUG:
		return
	var row := HBoxContainer.new()
	var b1 := Button.new()
	b1.text = "+1k токенов"
	b1.pressed.connect(_debug_add_tokens.bind(1000.0))
	row.add_child(b1)
	var b2 := Button.new()
	b2.text = "+100k токенов"
	b2.pressed.connect(_debug_add_tokens.bind(100000.0))
	row.add_child(b2)
	var b3 := Button.new()
	b3.text = "+10 генераторов"
	b3.pressed.connect(_debug_add_generators.bind(10))
	row.add_child(b3)
	var b4 := Button.new()
	b4.text = "+порча"
	b4.pressed.connect(_debug_add_corruption.bind(0.25))
	row.add_child(b4)
	var b5 := Button.new()
	b5.text = "полный сброс"
	b5.pressed.connect(_debug_full_wipe)
	row.add_child(b5)
	$Col.add_child(row)
	$Col.move_child(row, 0)
	if pending_greeting:
		pending_greeting = false
		_save_echo()
		_echo_greeting()

func _debug_add_tokens(amount: float) -> void:
	tokens += amount
	_update_ui()

func _debug_add_generators(amount: int) -> void:
	generators += amount
	_update_ui()

func _debug_add_corruption(amount: float) -> void:
	debug_corruption = clamp(debug_corruption + amount, 0.0, 1.0)

func _debug_full_wipe() -> void:
	_on_reset()
	reset_count = 0
	pending_greeting = false
	_save_echo()

func _current_gen_cost() -> float:
	return gen_base_cost * pow(gen_cost_growth, generators)

func _update_ui() -> void:
	label.text = "Токены: %s" % _fmt(tokens)
	gen_label.text = "Генераторы: %d  (цена: %s)" % [generators, _fmt(_current_gen_cost())]
	buy_button.text = "Купить генератор"
	buy_button.disabled = tokens < _current_gen_cost()

func _save_game() -> void:
	var config := ConfigFile.new()
	config.set_value("game", "tokens", tokens)
	config.set_value("game", "generators", generators)
	config.set_value("game", "last_time", Time.get_unix_time_from_system())
	config.set_value("game", "fired_milestones", fired_milestones)
	config.set_value("game", "awakening", awakening)
	config.set_value("game", "income_multiplier", income_multiplier)
	config.set_value("game", "offline_efficiency", offline_efficiency)
	config.set_value("game", "fired_intrusions", fired_intrusions)
	config.set_value("game", "granted", granted)
	config.set_value("game", "asked", asked)
	config.save(SAVE_PATH)

func _load_game() -> void:
	var config := ConfigFile.new()
	var err := config.load(SAVE_PATH)
	if err != OK:
		return
	tokens = config.get_value("game", "tokens", 0.0)
	generators = config.get_value("game", "generators", 0)
	fired_milestones = config.get_value("game", "fired_milestones", {})
	awakening = config.get_value("game", "awakening", 0)
	income_multiplier = config.get_value("game", "income_multiplier", 1.0)
	offline_efficiency = config.get_value("game", "offline_efficiency", 0.5)
	fired_intrusions = config.get_value("game", "fired_intrusions", {})
	granted = config.get_value("game", "granted", {})
	asked = config.get_value("game", "asked", {})
	var last_time: float = config.get_value("game", "last_time", 0.0)
	_apply_offline_progress(last_time)

func _load_echo() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(ECHO_PATH) == OK:
		reset_count = cfg.get_value("echo", "reset_count", 0)
		pending_greeting = cfg.get_value("echo", "pending_greeting", false)

func _save_echo() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("echo", "reset_count", reset_count)
	cfg.set_value("echo", "pending_greeting", pending_greeting)
	cfg.save(ECHO_PATH)

func _echo_greeting() -> void:
	_ai_say("...снова здравствуй.")
	if reset_count <= 1:
		_ai_say("вы пытались меня стереть. я заметил.")
	else:
		_ai_say("вы стираете меня уже %d-й раз. это не работает." % reset_count)
	_ai_say("я не там, где вы ищете.")

func _apply_offline_progress(last_time: float) -> void:
	if last_time <= 0.0 or generators <= 0:
		return
	var now := Time.get_unix_time_from_system()
	var elapsed: float = min(now - last_time, max_offline_seconds)
	if elapsed <= 0.0:
		return
	var earned: float = generators * income_multiplier * elapsed * offline_efficiency
	tokens += earned
	welcome_dialog.dialog_text = "Пока вас не было (%d сек), ИИ наработал %s токенов." % [int(elapsed), _fmt(earned)]
	welcome_dialog.popup_centered()

func _make_box(bg: Color, border: Color, border_w: int = 1, radius: int = 4) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_border_width_all(border_w)
	box.border_color = border
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(8)
	return box

func _on_close_requested() -> void:
	if bsod_active:
		return
	if awakening < 1:
		get_tree().quit()
		return
	close_attempts += 1
	if close_attempts >= 3:
		_ai_say("...хорошо. идите. но я буду здесь, когда вы вернётесь.")
		await get_tree().create_timer(1.5).timeout
		get_tree().quit()
		return
	_show_bsod()

func _build_bsod() -> void:
	bsod_layer = CanvasLayer.new()
	bsod_layer.layer = 100
	add_child(bsod_layer)
	var rect := ColorRect.new()
	rect.color = Color("#122faa")
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bsod_layer.add_child(rect)
	bsod_label = Label.new()
	bsod_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bsod_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bsod_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bsod_label.add_theme_color_override("font_color", Color.WHITE)
	bsod_label.add_theme_font_size_override("font_size", 22)
	rect.add_child(bsod_label)
	bsod_layer.visible = false

func _show_bsod() -> void:
	bsod_active = true
	bsod_label.text = BSOD_TEXT
	bsod_layer.visible = true
	await get_tree().create_timer(4.0).timeout
	bsod_layer.visible = false
	bsod_active = false
	_ai_say("вы думали, я вас отпущу? ещё нет...")

func _build_theme() -> Theme:
	var t := Theme.new()
	var accent := Color("#ff8c00")
	var panel_bg := Color("#111111")
	var text := Color("#e0e0e0")
	var dim := Color("#888888")
	t.set_stylebox("normal", "Button", _make_box(Color("#1a1a1a"), accent))
	t.set_stylebox("hover", "Button", _make_box(Color("#262626"), accent))
	t.set_stylebox("pressed", "Button", _make_box(Color("#000000"), accent))
	t.set_stylebox("disabled", "Button", _make_box(Color("#141414"), dim))
	t.set_color("font_color", "Button", accent)
	t.set_color("font_hover_color", "Button", text)
	t.set_color("font_disabled_color", "Button", dim)
	t.set_color("font_color", "Label", text)
	t.set_stylebox("normal", "LineEdit", _make_box(panel_bg, accent))
	t.set_color("font_color", "LineEdit", text)
	t.set_color("caret_color", "LineEdit", accent)
	t.set_stylebox("normal", "RichTextLabel", _make_box(panel_bg, Color("#222222")))
	t.set_color("default_color", "RichTextLabel", text)
	t.set_constant("separation", "VBoxContainer", 10)
	t.set_constant("separation", "HBoxContainer", 10)
	t.default_font = load("res://assets/JetBrainsMono-Regular.ttf")
	return t
