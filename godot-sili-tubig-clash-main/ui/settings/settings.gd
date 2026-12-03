extends Control

## The four sliders are all authored at value = 1.0 and GameSettings now
## defaults all four to DEFAULT_VOLUME, so a fresh install shows four identical
## rows at 100%. Keeping the scene and the autoload agreeing matters more than
## it looks: _ready() overwrites the scene values from GameSettings, so any
## disagreement between the two is invisible in the editor and only shows up as
## sliders jumping the moment the screen opens.
##
## The percentage readout beside each slider exists so that "they all read the
## same" is something a player (or a judge at a demo booth) can confirm at a
## glance instead of eyeballing four handle positions.

@onready var master_slider: HSlider = $Panel/VBox/MasterRow/MasterSlider
@onready var music_slider: HSlider = $Panel/VBox/MusicRow/MusicSlider
@onready var sfx_slider: HSlider = $Panel/VBox/SFXRow/SFXSlider
@onready var ambience_slider: HSlider = $Panel/VBox/AmbienceRow/AmbienceSlider
@onready var master_value: Label = $Panel/VBox/MasterRow/MasterValue
@onready var music_value: Label = $Panel/VBox/MusicRow/MusicValue
@onready var sfx_value: Label = $Panel/VBox/SFXRow/SFXValue
@onready var ambience_value: Label = $Panel/VBox/AmbienceRow/AmbienceValue
@onready var back_button: Button = $BackButton
@onready var about_button: Button = $AboutButton
@onready var credits_panel: Control = $CreditsPanel


func _ready() -> void:
	_bind(master_slider, master_value, GameSettings.master_volume, GameSettings.set_master_volume)
	_bind(music_slider, music_value, GameSettings.music_volume, GameSettings.set_music_volume)
	_bind(sfx_slider, sfx_value, GameSettings.sfx_volume, GameSettings.set_sfx_volume)
	_bind(ambience_slider, ambience_value, GameSettings.ambience_volume, GameSettings.set_ambience_volume)

	back_button.pressed.connect(_on_back_pressed)
	about_button.pressed.connect(_on_about_pressed)

	# Built by the overlay's own helper so this screen and the in-match panel
	# show the identical rows.
	MobileControls.add_settings_rows($Panel/VBox, $Panel/VBox/MasterRow/MasterLabel)
	_add_profile_reset_row()

	# So the Ambience slider has audible waves to act on while you're setting it.
	AudioManager.start_ambience_preview()


## One helper for all four rows rather than four near-identical blocks - the
## bug this file used to have was one row (ambience) drifting out of step with
## the others, and the cheapest way to stop that recurring is to make it
## impossible to configure a row differently by accident.
func _bind(slider: HSlider, readout: Label, initial: float, apply: Callable) -> void:
	slider.value = initial
	readout.text = "%d%%" % roundi(initial * 100.0)
	slider.value_changed.connect(apply)
	slider.value_changed.connect(func(value: float):
		readout.text = "%d%%" % roundi(value * 100.0))


func _exit_tree() -> void:
	AudioManager.stop_ambience_preview()


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://ui/title_screen/title_screen.tscn")


func _on_about_pressed() -> void:
	credits_panel.open()


func _unhandled_input(event: InputEvent) -> void:
	if credits_panel.visible and event.is_action_pressed("ui_cancel"):
		credits_panel.close()
		about_button.grab_focus()
		get_viewport().set_input_as_handled()


## Week 13: the player can see and erase what the game keeps about them.
## Built in code so settings.tscn does not need editing.
func _add_profile_reset_row() -> void:
	var row := HBoxContainer.new()
	row.name = "ProfileRow"
	var info := Label.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reset_button := Button.new()
	reset_button.text = "Reset solo record"
	row.add_child(info)
	row.add_child(reset_button)
	$Panel/VBox.add_child(row)

	var refresh := func() -> void:
		var s: Dictionary = PlayerProfile.stats
		# Week 14: "1 Sili wins" read wrong; pick the singular for exactly 1.
		info.text = "Solo vs bots: %d played, %d Sili %s, %d %s" % [
			s["solo_matches"], s["sili_wins"], "win" if s["sili_wins"] == 1 else "wins",
			s["tubig_survived"], "escape" if s["tubig_survived"] == 1 else "escapes"]
	refresh.call()
	PlayerProfile.changed.connect(refresh)
	tree_exiting.connect(func() -> void: PlayerProfile.changed.disconnect(refresh))

	reset_button.pressed.connect(func() -> void:
		ModalDialog.show_confirm("Reset solo record?",
			"This deletes your saved results against bots on this device. It cannot be undone.",
			"Reset", "Cancel", PlayerProfile.reset))
