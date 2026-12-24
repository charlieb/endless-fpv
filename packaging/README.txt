Godot FPV Fixed-Wing Simulator - Version @VERSION@
==================================================

An open-source, modular FPV fixed-wing flight simulator built with Godot 4.7.
This package is a standalone release build; no Godot installation is required.


Requirements
------------
Linux:   64-bit x86_64 distribution with a Vulkan-capable GPU and driver
         (the project uses Godot's Forward+ renderer).
Windows: 64-bit Windows 10 or newer with a Vulkan-capable GPU and driver.

These builds are not code-signed. On Linux you may need to mark the binary as
executable. On Windows, SmartScreen may show an "unknown publisher" prompt;
choose "More info" -> "Run anyway" only if you trust where you obtained it.


Running
-------
Linux:
  unzip godot-fpv-sim-@VERSION@-linux-x86_64.zip
  cd godot-fpv-sim-@VERSION@-linux-x86_64
  chmod +x godot-fpv-sim.x86_64
  ./godot-fpv-sim.x86_64

Windows:
  Extract godot-fpv-sim-@VERSION@-windows-x86_64.zip, then run
  godot-fpv-sim.exe.


Keyboard controls
-----------------
  W / S ................. Throttle high / low (release for cruise)
  A / D ................. Yaw (rudder)
  Left / Right arrows ... Roll
  Down / Up arrows ...... Pitch up / pitch down
  1 / 2 / 3 ............. Flight assist: 1 = Acro, 2 = Stabilized,
                          3 = Assist+
  R ..................... Reset aircraft
  N ..................... Generate a new random world
  O ..................... Toggle demo autopilot (move a stick/arrow to take over)
  ` (backtick) .......... Toggle the runtime parameter tuner


Gamepad controls (Mode 2 mapping)
---------------------------------
  Left stick X .......... Yaw
  Left stick Y .......... Throttle
  Right stick X ......... Roll
  Right stick Y ......... Pitch
  Back button ........... Reset aircraft
  Keyboard 1 / 2 / 3 .... Flight assist selection

When a USB RC transmitter is connected as controller 0 and is recognized
(EdgeTX / OpenTX / ELRS / Crossfire / common radio brands), it takes priority
over the gamepad and uses the AETR profile. Its configured 3-position switch
selects the assist mode.


Flight assist modes
-------------------
  ACRO ....... Direct angular-rate control; the pilot owns attitude.
  STABILIZED . Self-leveling bank/pitch envelope.
  ASSIST+ .... Stabilization, altitude floor cushion, and predictive lane assist.


Runtime parameter tuner
-----------------------
Press ` to open the tuner. Changes apply live to the aircraft, assist, input,
camera, and terrain parameters. "Save .tres" stores the aircraft preset in the
Godot user data folder under presets/custom_wing.tres; "Load .tres" restores it
and "Reset" restores the shipped defaults.


Troubleshooting
---------------
- The simulator requires Vulkan. If the window fails to open, update your GPU
  drivers and confirm that Vulkan is available.
- On Linux, launch from a terminal to see startup diagnostics and error output.
- If a gamepad or RC radio is not detected, reconnect it before launching and
  check that it appears as controller 0.


License notices
---------------
This package includes the Godot Engine runtime. See GODOT_LICENSE.txt for the
Godot Engine MIT license notice. The simulator's own source/license terms are
available from the project source repository.
