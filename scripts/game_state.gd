extends Node

## Autoload singleton. Tiny persistent flag used across scene reloads —
## autoloads survive get_tree().reload_current_scene(), unlike everything
## in the reloaded scene tree itself.

## Set to true by Restart right before reloading the scene; consumed
## (reset to false) by the Player's _ready() on the next load, so Restart
## drops straight into gameplay instead of showing the Start screen again.
var skip_start_menu: bool = false
