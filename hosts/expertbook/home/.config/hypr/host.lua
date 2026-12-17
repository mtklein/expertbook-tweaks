local held = { locked = true, repeating = true }
o.bind("SHIFT + XF86MonBrightnessUp", "White point cooler", "white-point cooler", held)
o.bind("SHIFT + XF86MonBrightnessDown", "White point warmer", "white-point warmer", held)
o.bind("XF86KbdLightOnOff", "Keyboard backlight", "keyboard-backlight cycle", { locked = true })
o.bind("XF86KbdBrightnessUp", "Keyboard backlight up", "keyboard-backlight up", held)
o.bind("XF86KbdBrightnessDown", "Keyboard backlight down", "keyboard-backlight down", held)
