@tool
extends EditorPlugin

const QR = preload("res://addons/android_qr_pairing/qr.gd")
const WIFI_MENU_ID = 2147483000
var qr_dialog: AcceptDialog
var deploy_button: MenuButton
var native_deploy_handler: Callable
var remote_deploy_forced_enabled = false
var remote_deploy_native_tooltip = ""
var qr_menu_icon: Texture2D
var log_after_pair_until = 0
var pairing_log: FileAccess
var log_started: int = 0
var panel: VBoxContainer
var status: Label
var listing: RichTextLabel
var picture: TextureRect
var pair: Button
var cancel: Button
var timer: Timer
var worker: Thread
var action = ""
var instance = ""
var password = ""
var deadline = 0
var sdk_adb = ""

func _enter_tree() -> void:
	panel = VBoxContainer.new()
	panel.name = "Android wireless debug"
	panel.custom_minimum_size.x = 220
	pair = _button("Pair with QR", _new_qr)
	cancel = _button("Cancel QR", _cancel)
	cancel.disabled = true
	pair.hide()
	cancel.hide()
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = ""
	panel.add_child(status)
	picture = TextureRect.new()
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	picture.hide()
	panel.add_child(picture)
	listing = RichTextLabel.new()
	listing.size_flags_vertical = Control.SIZE_EXPAND_FILL
	listing.custom_minimum_size.y = 120
	panel.add_child(listing)
	listing.hide()
	picture.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	picture.visibility_changed.connect(func() -> void: status.visible = not picture.is_visible_in_tree())
	qr_dialog = AcceptDialog.new()
	qr_dialog.title = "Android wireless debug"
	qr_dialog.get_ok_button().hide()
	get_editor_interface().get_base_control().add_child(qr_dialog)
	qr_dialog.add_child(panel)
	qr_dialog.visibility_changed.connect(_on_qr_dialog_visibility_changed)
	timer = Timer.new()
	timer.timeout.connect(_tick)
	panel.add_child(timer)
	timer.start(2.5)
	set_process(true)
	tools_item_name = _loc("tool")
	add_tool_menu_item(tools_item_name, _show_qr_dialog)
	call_deferred("_install_remote_deploy_item")

func _exit_tree() -> void:
	set_process(false)
	_finish_pairing_log("plugin_disabled")
	timer.stop()
	_clear()
	if worker != null:
		worker.wait_to_finish()
		worker = null
	remove_tool_menu_item(tools_item_name)
	_uninstall_remote_deploy_item()
	qr_dialog.queue_free()

func _button(title: String, fn: Callable) -> Button:
	var b = Button.new()
	b.text = title
	b.pressed.connect(fn)
	panel.add_child(b)
	return b

func _adb() -> String:
	var settings = get_editor_interface().get_editor_settings()
	var key = "export/android/android_sdk_path"
	if not settings.has_setting(key):
		return ""
	var sdk = str(settings.get_setting(key)).strip_edges()
	if sdk.is_empty():
		return ""
	var filename = "adb.exe" if OS.get_name() == "Windows" else "adb"
	var path = sdk.path_join("platform-tools").path_join(filename)
	if FileAccess.file_exists(path):
		return path
	return ""

func _new_qr() -> void:
	_begin_pairing_log()
	if _adb().is_empty():
		status.text = _loc("adb")
		_finish_pairing_log("adb_not_found")
		return
	var crypto = Crypto.new()
	var nonce = crypto.generate_random_bytes(5)
	var token = crypto.generate_random_bytes(12)
	if nonce.size() != 5 or token.size() != 12:
		status.text = _loc("session")
		_finish_pairing_log("qr_generation_failed")
		return
	instance = "studio-" + nonce.hex_encode()
	password = token.hex_encode()
	deadline = Time.get_ticks_msec() + 90000
	picture.texture = QR.render("WIFI:T:ADB;S:%s;P:%s;;" % [instance, password])
	picture.show()
	_log_pairing("qr_displayed")
	pair.disabled = true
	cancel.disabled = false
	status.text = _loc("scan")
	_scan()

func _clear() -> void:
	instance = ""
	password = ""
	picture.texture = null
	picture.hide()
	pair.disabled = false
	cancel.disabled = true

func _cancel() -> void:
	_clear()
	status.text = ""

func _tick() -> void:
	if not instance.is_empty() and Time.get_ticks_msec() >= deadline:
		_clear()
		_finish_pairing_log("qr_expired")
		status.text = _loc("expired")
	if not _adb().is_empty():
		_scan()

func _scan() -> void:
	if worker != null:
		return
	sdk_adb = _adb()
	if sdk_adb.is_empty():
		status.text = _loc("adb")
		return
	_launch("scan", PackedStringArray())

func _launch(kind: String, args: PackedStringArray) -> void:
	_log_pairing("command_started", {"kind": kind})
	var t = Thread.new()
	if t.start(_run.bind(sdk_adb, kind, args)) != OK:
		status.text = _loc("thread")
		return
	action = kind
	worker = t

func _run(path: String, kind: String, args: PackedStringArray) -> Dictionary:
	var out = []
	if kind == "pair":
		var code = OS.execute(path, args, out, true)
		return {"exit": code, "ok": code == 0 and not out.is_empty() and str(out[0]).contains("Successfully paired")}
	var mdns_code = OS.execute(path, PackedStringArray(["mdns", "services"]), out, true)
	var mdns = str(out[0]) if not out.is_empty() else ""
	out.clear()
	var devices_code = OS.execute(path, PackedStringArray(["devices", "-l"]), out, true)
	return {"mdns_exit": mdns_code, "devices_exit": devices_code, "mdns": mdns, "mdns_ok": mdns_code == 0, "devices_ok": devices_code == 0, "devices": str(out[0]) if not out.is_empty() else ""}

func _process(_delta: float) -> void:
	if is_instance_valid(deploy_button) and native_deploy_handler.is_valid():
		_ensure_remote_deploy_item()
		_enable_remote_deploy_for_qr()
	if log_after_pair_until != 0 and Time.get_ticks_msec() >= log_after_pair_until:
		log_after_pair_until = 0
		_finish_pairing_log("post_pair_observation_complete")
	if worker == null or worker.is_alive():
		return
	var result = worker.wait_to_finish()
	worker = null
	_log_pairing("command_result", {"kind": action, "result": result})
	if action == "pair":
		pair.disabled = false
		if result.ok:
			if pairing_log != null:
				log_after_pair_until = Time.get_ticks_msec() + 30000
			qr_dialog.hide()
		else:
			status.text = _loc("failed")
			_finish_pairing_log("pairing_failed")
		_scan()
		return
	var text = str(result.devices).strip_edges() + "\n\nWi-Fi services detected:"
	var matches = []
	var endpoint = RegEx.new()
	endpoint.compile("^[0-9A-Fa-f:.%\\[\\]]+:[0-9]{1,5}$")
	for line in str(result.mdns).split("\n"):
		var fields = line.replace("\t", " ").strip_edges().split(" ", false)
		if fields.size() != 3:
			continue
		if fields[1].begins_with("_adb-tls-connect._tcp"):
			text += "\n" + fields[0] + " — " + fields[2]
		if not instance.is_empty() and fields[0] == instance and fields[1].begins_with("_adb-tls-pairing._tcp") and endpoint.search(fields[2]) != null:
			if not matches.has(fields[2]):
				matches.append(fields[2])
	listing.text = text
	if not result.mdns_ok or not result.devices_ok:
		_clear()
		status.text = _loc("mdns")
	elif not instance.is_empty() and Time.get_ticks_msec() < deadline:
		if matches.size() > 1:
			_clear()
			status.text = _loc("multiple")
		elif matches.size() == 1:
			_log_pairing("pairing_endpoint_selected", {"endpoint": matches[0]})
			var token = password
			_clear()
			status.text = _loc("progress")
			_launch("pair", PackedStringArray(["pair", matches[0], token]))
			pair.disabled = worker != null

func _find_remote_deploy(node: Node, remote_icon: Texture2D) -> MenuButton:
	if node is MenuButton and node.icon == remote_icon:
		return node
	for child in node.get_children():
		var found = _find_remote_deploy(child, remote_icon)
		if found != null:
			return found
	return null

func _install_remote_deploy_item() -> void:
	if not is_instance_valid(qr_dialog) or qr_dialog.is_queued_for_deletion():
		return
	var root = get_editor_interface().get_base_control()
	if root.has_theme_icon("PlayRemote", "EditorIcons"):
		deploy_button = _find_remote_deploy(root, root.get_theme_icon("PlayRemote", "EditorIcons"))
	if deploy_button == null:
		push_warning("Android Wi-Fi: Remote Deploy menu not found.")
		return
	var popup = deploy_button.get_popup()
	var connections = popup.id_pressed.get_connections()
	if connections.size() != 1:
		push_warning("Android QR Pairing: unexpected Remote Deploy signal connections.")
		return
	var handler: Callable = connections[0]["callable"]
	var receiver = handler.get_object()
	if not handler.is_valid() or not (receiver is Node) or not receiver.is_ancestor_of(deploy_button) or connections[0]["flags"] != 0:
		push_warning("Android QR Pairing: unsupported Remote Deploy handler.")
		return
	if popup.id_pressed.connect(_on_wifi_menu_pressed) != OK:
		return
	native_deploy_handler = handler
	popup.id_pressed.disconnect(handler)
	deploy_button.about_to_popup.connect(_ensure_remote_deploy_item)
	_ensure_remote_deploy_item()
	_enable_remote_deploy_for_qr()

func _enable_remote_deploy_for_qr() -> void:
	var popup = deploy_button.get_popup()
	if popup.get_item_index(WIFI_MENU_ID) == -1:
		return
	if deploy_button.disabled:
		remote_deploy_native_tooltip = deploy_button.tooltip_text
		remote_deploy_forced_enabled = true
		deploy_button.tooltip_text = "Remote Deploy"
		deploy_button.disabled = false

func _ensure_remote_deploy_item() -> void:
	if not is_instance_valid(deploy_button):
		return
	var popup = deploy_button.get_popup()
	var index = popup.get_item_index(WIFI_MENU_ID)
	if index != -1:
		return
	if qr_menu_icon == null:
		qr_menu_icon = _make_qr_menu_icon()
	popup.add_icon_item(qr_menu_icon, "Android QR Pairing", WIFI_MENU_ID)


func _make_qr_menu_icon() -> Texture2D:
	var svg = """
<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
  <path fill="none" stroke="#b8c2d0" stroke-width="2" d="M2 2h4v4H2z M10 2h4v4h-4z M2 10h4v4H2z"/>
  <path fill="#b8c2d0" d="M9 9h2v2H9z M12 9h3v2h-3z M9 12h2v3H9z M12 12h3v3h-3z"/>
</svg>
"""
	var image = Image.new()
	if image.load_svg_from_string(svg) != OK:
		return null
	return ImageTexture.create_from_image(image)

func _on_wifi_menu_pressed(id: int) -> void:
	if id == WIFI_MENU_ID:
		call_deferred("_show_qr_dialog")
	elif native_deploy_handler.is_valid():
		native_deploy_handler.call(id)

func _show_qr_dialog() -> void:
	if not is_instance_valid(qr_dialog) or qr_dialog.is_queued_for_deletion():
		return
	qr_dialog.popup_centered(Vector2i(260, 265))
	if worker != null and action == "pair":
		status.text = _loc("progress")
		return
	_clear()
	_new_qr()

func _on_qr_dialog_visibility_changed() -> void:
	if not qr_dialog.visible:
		if log_after_pair_until == 0:
			_finish_pairing_log("dialog_closed")
		if not instance.is_empty():
			_cancel()

func _uninstall_remote_deploy_item() -> void:
	if not is_instance_valid(deploy_button):
		return
	if not native_deploy_handler.is_valid():
		return
	if deploy_button.about_to_popup.is_connected(_ensure_remote_deploy_item):
		deploy_button.about_to_popup.disconnect(_ensure_remote_deploy_item)
	var popup = deploy_button.get_popup()
	var index = popup.get_item_index(WIFI_MENU_ID)
	if index != -1:
		popup.remove_item(index)
	if popup.id_pressed.is_connected(_on_wifi_menu_pressed):
		popup.id_pressed.disconnect(_on_wifi_menu_pressed)
	if not popup.id_pressed.is_connected(native_deploy_handler):
		popup.id_pressed.connect(native_deploy_handler)
	if remote_deploy_forced_enabled and popup.item_count == 0:
		deploy_button.disabled = true
		if deploy_button.tooltip_text == "Remote Deploy":
			deploy_button.tooltip_text = remote_deploy_native_tooltip
	remote_deploy_forced_enabled = false
	native_deploy_handler = Callable()


var tools_item_name: String
const UI_TEXT = {"connecting": ["Paired. Connecting…", "Abbinato. Connessione in corso…", "Associé. Connexion en cours…", "Gekoppelt. Verbindung wird hergestellt…", "Vinculado. Conectando…"], "connect_timeout": ["Paired, but ADB did not confirm the connection within 60 seconds. Check Wireless debugging and adb devices.", "Abbinato, ma ADB non ha confermato la connessione entro 60 secondi. Controlla Debug wireless e adb devices.", "Associé, mais ADB n’a pas confirmé la connexion sous 60 secondes. Vérifiez le débogage sans fil et adb devices.", "Gekoppelt, aber ADB hat die Verbindung nicht innerhalb von 60 Sekunden bestätigt. Kabelloses Debugging und adb devices prüfen.", "Vinculado, pero ADB no confirmó la conexión en 60 segundos. Comprueba Depuración inalámbrica y adb devices."],

	"tool": [
		"Pair another Android device (QR)",
		"Abbina un altro dispositivo Android (QR)",
		"Associer un autre appareil Android (QR)",
		"Weiteres Android-Gerät koppeln (QR)",
		"Vincular otro dispositivo Android (QR)"
	],
	"adb": [
		"ADB not found: configure the Android SDK Path in the editor.",
		"ADB non trovato: configura il percorso dell’SDK Android nell’editor.",
		"ADB introuvable : configurez le chemin du SDK Android dans l’éditeur.",
		"ADB nicht gefunden: Pfad zum Android-SDK im Editor einstellen.",
		"No se encontró ADB: configura la ruta del SDK de Android en el editor."
	],
	"expired": [
		"QR expired. Reopen this window to try again.",
		"QR scaduto. Riapri la finestra per riprovare.",
		"Code QR expiré. Rouvrez la fenêtre pour réessayer.",
		"QR-Code abgelaufen. Fenster erneut öffnen.",
		"El código QR caducó. Vuelve a abrir la ventana."
	],
	"progress": [
		"Pairing in progress…",
		"Abbinamento in corso…",
		"Association en cours…",
		"Kopplung läuft…",
		"Vinculación en curso…"
	],
	"failed": [
		"Pairing failed. Reopen this window to try again.",
		"Abbinamento non riuscito. Riapri la finestra per riprovare.",
		"Échec de l’association. Rouvrez la fenêtre pour réessayer.",
		"Kopplung fehlgeschlagen. Fenster erneut öffnen.",
		"No se pudo vincular. Vuelve a abrir la ventana."
	],
	"mdns": [
		"ADB or mDNS unavailable. Check SDK Platform-Tools.",
		"ADB o mDNS non disponibile. Controlla SDK Platform-Tools.",
		"ADB ou mDNS indisponible. Vérifiez SDK Platform-Tools.",
		"ADB oder mDNS nicht verfügbar. SDK Platform-Tools prüfen.",
		"ADB o mDNS no está disponible. Comprueba SDK Platform-Tools."
	],
	"session": [
		"Unable to create a QR session.",
		"Impossibile creare una sessione QR.",
		"Impossible de créer une session QR.",
		"QR-Sitzung konnte nicht erstellt werden.",
		"No se pudo crear una sesión QR."
	],
	"thread": [
		"Unable to start ADB.",
		"Impossibile avviare ADB.",
		"Impossible de démarrer ADB.",
		"ADB konnte nicht gestartet werden.",
		"No se pudo iniciar ADB."
	],
	"multiple": [
		"Multiple addresses found. Reopen this window to try again.",
		"Trovati più indirizzi. Riapri la finestra per riprovare.",
		"Plusieurs adresses détectées. Rouvrez la fenêtre pour réessayer.",
		"Mehrere Adressen gefunden. Fenster erneut öffnen.",
		"Se encontraron varias direcciones. Vuelve a abrir la ventana."
	],
	"scan": [
		"Scan this QR code from Android Wireless debugging.",
		"Scansiona il QR dal debug wireless di Android.",
		"Scannez ce code QR depuis le débogage sans fil Android.",
		"QR-Code über kabelloses Debugging auf Android scannen.",
		"Escanea el código QR desde Depuración inalámbrica de Android."
	]
}

func _loc(key: String) -> String:
	var locale: String
	if TranslationServer.has_method("get_tool_locale"):
		locale = str(TranslationServer.call("get_tool_locale"))
	else:
		locale = str(get_editor_interface().get_editor_settings().get_setting("interface/editor/editor_language"))
	var language = locale.replace("-", "_").split("_")[0].to_lower()
	var index: int = {"it": 1, "fr": 2, "de": 3, "es": 4}.get(language, 0)
	return UI_TEXT[key][index]

const PAIRING_LOG_DIR = "user://android_wifi/pairing_logs"

func _begin_pairing_log() -> void:
	log_after_pair_until = 0
	_finish_pairing_log("replaced")
	var directory = ProjectSettings.globalize_path(PAIRING_LOG_DIR)
	var error = DirAccess.make_dir_recursive_absolute(directory)
	if error != OK and not DirAccess.dir_exists_absolute(directory):
		push_warning("Android Wi-Fi: cannot create pairing log directory: " + directory)
		return
	log_started = Time.get_ticks_msec()
	var stamp = Time.get_datetime_string_from_system().replace(":", "-")
	var filename = "pairing_%s_%s_%s.log" % [stamp, OS.get_process_id(), log_started]
	var log_path = directory.path_join(filename)
	pairing_log = FileAccess.open(log_path, FileAccess.WRITE)
	if pairing_log == null:
		push_warning("Android Wi-Fi: cannot write pairing log: " + log_path)
		return
	print("Android Wi-Fi pairing log: ", log_path)
	_log_pairing("session_started", {"godot": str(Engine.get_version_info().get("string", "")), "os": OS.get_name()})

func _log_pairing(event: String, details: Dictionary = {}) -> void:
	if pairing_log == null:
		return
	pairing_log.store_line(JSON.stringify({"ms": Time.get_ticks_msec() - log_started, "event": event, "details": details}))
	pairing_log.flush()

func _finish_pairing_log(reason: String) -> void:
	if pairing_log == null:
		return
	_log_pairing("session_finished", {"reason": reason})
	pairing_log.close()
	pairing_log = null
