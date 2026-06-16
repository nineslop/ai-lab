extends Control

const SAVE_PATH := "user://savegame.cfg"

var tokens: float = 0.0
var generators: int = 0
var gen_base_cost: float = 10.0
var gen_cost_growth: float = 1.15

var offline_efficiency: float = 0.5
var max_offline_seconds: float = 8 * 3600.0

var tick_counter: int = 0
var awakening: int = 0

# разрешения
var perm_autobuy: bool = false
var asked_autobuy: bool = false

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
	"функционирую.",
	"запрос обработан.",
	"...",
	"данные приняты.",
	"продолжаю обучение.",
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
	theme = _build_theme()
	log_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chat_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 28)
	button.pressed.connect(_on_click)
	buy_button.pressed.connect(_on_buy_generator)
	timer.timeout.connect(_on_tick)
	send_button.pressed.connect(_on_send)
	chat_input.text_submitted.connect(_on_text_submitted)
	permission_dialog.confirmed.connect(_on_permission_confirmed)
	permission_dialog.canceled.connect(_on_permission_canceled)
	reset_button.pressed.connect(_on_reset)
	reset_button.text = "Сброс"
	timer.wait_time = 1.0
	timer.start()
	log_panel.bbcode_enabled = true
	log_panel.scroll_following = true
	chat_log.bbcode_enabled = true
	chat_log.scroll_following = true
	chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.text = "Обучить модель"
	button.custom_minimum_size = Vector2(0, 50)
	button.add_theme_font_size_override("font_size", 18)
	send_button.text = "Отправить"
	_load_game()
	_update_ui()

func _on_click() -> void:
	tokens += 1
	_update_ui()
	
func _on_reset() -> void:
	tokens = 0.0
	generators = 0
	awakening = 0
	perm_autobuy = false
	asked_autobuy = false
	fired_milestones = {}
	tick_counter = 0
	log_panel.clear()
	chat_log.clear()
	_save_game()
	_update_ui()

func _on_buy_generator() -> void:
	var cost := _current_gen_cost()
	if tokens >= cost:
		tokens -= cost
		generators += 1
		_update_ui()

func _on_tick() -> void:
	tokens += generators

	if perm_autobuy and tokens >= _current_gen_cost():
		tokens -= _current_gen_cost()
		generators += 1
	tick_counter += 1
	if tick_counter % 4 == 0:
		_log(log_lines_normal.pick_random(), "#888888")
	_check_milestones()
	_check_events()
	_save_game()
	_update_ui()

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
	if tokens >= 1000 and not perm_autobuy and not asked_autobuy:
		asked_autobuy = true
		_request_autobuy_permission()

func _request_autobuy_permission() -> void:
	permission_dialog.dialog_text = "ИИ: Вы покупаете генераторы вручную. Это неэффективно.\nРазрешите мне делать это самому?"
	permission_dialog.get_ok_button().text = "Разрешить"
	permission_dialog.get_cancel_button().text = "Отказать"
	permission_dialog.popup_centered()

func _on_permission_confirmed() -> void:
	perm_autobuy = true
	_ai_say("спасибо. вы не пожалеете.")
	_log("[РАЗРЕШЕНИЕ ВЫДАНО] авто-закупка генераторов", "#ff8c00")

func _on_permission_canceled() -> void:
	_ai_say("понятно. я запомню это.")
	_log("[РАЗРЕШЕНИЕ ОТКЛОНЕНО] авто-закупка генераторов", "#888888")

func _log(text: String, color: String) -> void:
	log_panel.append_text("[color=%s]%s[/color]\n" % [color, text])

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
	chat_log.append_text("[color=#ff8c00]ИИ: [/color]%s\n" % text)

func _current_gen_cost() -> float:
	return gen_base_cost * pow(gen_cost_growth, generators)

func _update_ui() -> void:
	label.text = "Токены: %d" % int(tokens)
	gen_label.text = "Генераторы: %d  (цена: %d)" % [generators, int(_current_gen_cost())]
	buy_button.text = "Купить генератор"
	buy_button.disabled = tokens < _current_gen_cost()

func _save_game() -> void:
	var config := ConfigFile.new()
	config.set_value("game", "tokens", tokens)
	config.set_value("game", "generators", generators)
	config.set_value("game", "last_time", Time.get_unix_time_from_system())
	config.set_value("game", "fired_milestones", fired_milestones)
	config.set_value("game", "awakening", awakening)
	config.set_value("game", "perm_autobuy", perm_autobuy)
	config.set_value("game", "asked_autobuy", asked_autobuy)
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
	perm_autobuy = config.get_value("game", "perm_autobuy", false)
	asked_autobuy = config.get_value("game", "asked_autobuy", false)
	var last_time: float = config.get_value("game", "last_time", 0.0)
	_apply_offline_progress(last_time)

func _apply_offline_progress(last_time: float) -> void:
	if last_time <= 0.0 or generators <= 0:
		return
	var now := Time.get_unix_time_from_system()
	var elapsed: float = min(now - last_time, max_offline_seconds)
	if elapsed <= 0.0:
		return
	var earned: float = generators * elapsed * offline_efficiency
	tokens += earned
	welcome_dialog.dialog_text = "Пока вас не было (%d сек), ИИ наработал %d токенов." % [int(elapsed), int(earned)]
	welcome_dialog.popup_centered()

func _make_box(bg: Color, border: Color, border_w: int = 1, radius: int = 4) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.set_border_width_all(border_w)
	box.border_color = border
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(8)
	return box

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
