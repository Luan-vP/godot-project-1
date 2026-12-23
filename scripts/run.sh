#!/usr/bin/env bash
# Run a level or demo straight from the command line.
#
#   scripts/run.sh                 list what can be run
#   scripts/run.sh play            the game, fullscreen
#   scripts/run.sh play -- --resolution 844x390
#                                  in a phone-sized landscape window instead
#   scripts/run.sh carousel        run the fluid carousel
#   scripts/run.sh eyes --fresh    clear compiled shaders first, then run
#   scripts/run.sh synth -- --resolution 1280x720
#                                  anything after -- is passed to Godot
#
# Godot is found from $GODOT, then godot4 / godot on PATH, then the usual
# macOS app locations. The project is imported on first run, and compute
# shaders are recompiled automatically when the shared fluid parameter block
# has changed since they were built (Godot does not notice that on its own).

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMPORTED="$ROOT/.godot/imported"
SHADER_DIR="$ROOT/features/fluid/shaders/compute"
EXPECTED_GODOT="4.4"

usage() {
	cat <<'USAGE'
Usage: scripts/run.sh <name> [--fresh] [-- <godot args>]

  play       The game as every player sees it (run/main_scene): the splash,
             then the fluid carousel. Backspace goes to the demo menu.
             Fullscreen, unless the Godot args set a window size or mode
             (--resolution, --windowed, --maximized).
  splash     Just the splash: the logo printed in the tank and swirled away.
  menu       Click into any of the demos below; Backspace comes back.
  band       The eye tank as a band: each eye plays one part of a song
             (78-92 bpm) while it floats clear of the walls. WASD tilts, drag stirs.
  spout      Level 3: RT or touch fires 8-20 bubbles a bar at the ducks on
             the pins. A bubble sticks round the first free duck it hits,
             plays on the next sixteenth and pops; the duck is gone until the
             next bar, and every note echoes twice. The spout's jet and the
             bubbles stir and paint the tank. Stick or A/D aims, Q/E move the
             key, Enter or Y swaps scale; touch aims, top-right buttons move
             key/scale.
  spout-shell
             Level 3's common shell: a spout over a field of pins, the eye
             band playing behind. Stick or A/D aims, Space plucks the pin
             aimed at, Q/E and Z/X move the key, Enter or Y swaps scale;
             touch aims, top-right buttons move key/scale.
  birds      Flying flocks of birds singing 3-against-4. B is a snare: tap a
             rhythm to favour its flocks; hold it and the others scatter.
  boatmen    The same, as waterboatmen rowing in strokes and glides
             (also: waterboatmen, boids).
  carousel   The eye band, a spout and a flock in turn, sliding over one
             shared tank and one continuous band. The flock is waterboatmen
             or birds, 50:50, picked each time you arrive. Swipe (or drag) along the bottom to change level.
  synth      Synth voices. A-K hold notes, Up/Down glide, 1/2/3 waveform,
             R plays a phrase, Space holds a high note.
  groove     Floaty synthwave loop at 70 bpm: rendered drums plus live bass and
             pads on the step grid. Space plays, 1/2 drum layers, B bass, P pads.
  audio      Audio foundation: bus sliders and mutes, loop layers, the
             smoothed effect fader.
  motion     Device tilt readout: the live source, its raw gravity, jogs and
             haptics. Tilt a Deck or a phone, or arrows on a desktop; C or
             the right stick click recentres.
  comfort    Comfort options (#17): haptics strength.
  prs        Open pull requests on GitHub. Picking one builds and swaps to it
             only on the Deck (scripts/deck-demo.sh); elsewhere it just lists.

Everywhere: Up/Down nudge the tempo 2 bpm, Left/Right 10 bpm (d-pad on a pad).

Options:
  --fresh    Delete compiled compute shaders and reimport before running.
  -h, --help Show this help.
USAGE
}

# Keep in step with DemoMenu.DEMOS in features/ui/demo_menu/demo_menu.gd.
scene_for() {
	case "$1" in
		play) echo "res://features/splash/splash.tscn" ;;
		splash) echo "res://features/splash/splash.tscn" ;;
		menu | levels) echo "res://features/ui/demo_menu/demo_menu.tscn" ;;
		band | eye-band | eyes) echo "res://features/levels/carousel/solo/eye_band.tscn" ;;
		spout | level3) echo "res://features/levels/carousel/solo/spout.tscn" ;;
		spout-shell | level3-shell) echo "res://features/levels/carousel/solo/spout_shell.tscn" ;;
		birds) echo "res://features/levels/carousel/solo/birds.tscn" ;;
		waterboatmen | boatmen | boids) echo "res://features/levels/carousel/solo/waterboatmen.tscn" ;;
		carousel | fluid-carousel) echo "res://features/levels/carousel/fluid_carousel.tscn" ;;
		synth) echo "res://core/audio/synth_demo.tscn" ;;
		groove) echo "res://core/audio/groove_demo.tscn" ;;
		audio) echo "res://core/audio/audio_demo.tscn" ;;
		motion | tilt) echo "res://core/motion/motion_demo.tscn" ;;
		comfort) echo "res://features/ui/comfort_settings/comfort_settings_demo.tscn" ;;
		prs | pulls) echo "res://features/ui/pr_picker/pr_picker.tscn" ;;
		*) return 1 ;;
	esac
}

find_godot() {
	if [ -n "${GODOT:-}" ]; then
		if [ ! -x "$GODOT" ]; then
			echo "GODOT is set to '$GODOT', which is not an executable file." >&2
			return 1
		fi
		echo "$GODOT"
		return
	fi
	local candidate
	for candidate in godot4 godot; do
		if command -v "$candidate" >/dev/null 2>&1; then
			command -v "$candidate"
			return
		fi
	done
	for candidate in \
		"/Applications/Godot.app/Contents/MacOS/Godot" \
		"$HOME/Applications/Godot.app/Contents/MacOS/Godot"; do
		if [ -x "$candidate" ]; then
			echo "$candidate"
			return
		fi
	done
	return 1
}

count_compiled_shaders() {
	ls "$IMPORTED" 2>/dev/null | grep -c '\.glsl-.*\.res$' || true
}

count_shader_sources() {
	ls "$SHADER_DIR"/*.glsl 2>/dev/null | wc -l | tr -d ' '
}

# True when a compute shader or the parameter block they all #include is newer
# than the oldest compiled shader. Godot keys reimport on each .glsl file's own
# content, so an edit to the shared include leaves every pass compiled against
# the old layout and the fluid silently stops moving.
shaders_are_stale() {
	local oldest
	oldest="$(ls -tr "$IMPORTED"/*.glsl-*.res 2>/dev/null | head -n 1)"
	[ -z "$oldest" ] && return 0
	local source
	for source in "$SHADER_DIR"/*.glsl "$SHADER_DIR"/*.glslinc; do
		[ "$source" -nt "$oldest" ] && return 0
	done
	return 1
}

# True when a script is newer than Godot's global class cache. The cache is
# only rebuilt by an import, so a class_name added since the last one (pulled
# from main, say) is unknown at run time and every script using it fails to
# parse.
class_cache_is_stale() {
	local cache="$ROOT/.godot/global_script_class_cache.cfg"
	[ ! -f "$cache" ] && return 0
	[ -n "$(find "$ROOT" -path "$ROOT/.godot" -prune -o -name '*.gd' -newer "$cache" -print -quit)" ]
}

clear_compiled_shaders() {
	rm -f "$IMPORTED"/*.glsl-*
}

import_project() {
	echo "Importing the project (compiling compute shaders needs a window, not --headless)..."
	# Import exits non-zero on harmless warnings, so judge it by what it produced.
	"$GODOT_BIN" --path "$ROOT" --import >/dev/null 2>&1 || true
	# Godot leaves the class cache alone when nothing in it changed; mark it
	# fresh so an edit that adds no class doesn't reimport on every run.
	touch "$ROOT/.godot/global_script_class_cache.cfg"
	local compiled expected
	compiled="$(count_compiled_shaders)"
	expected="$(count_shader_sources)"
	if [ "$compiled" -lt "$expected" ]; then
		echo "Import compiled $compiled of $expected compute shaders; the fluid will not run." >&2
		echo "Run '$GODOT_BIN --path $ROOT --import' to see why." >&2
		exit 1
	fi
}

name=""
fresh=0
godot_args=()
while [ $# -gt 0 ]; do
	case "$1" in
		-h | --help) usage; exit 0 ;;
		--fresh) fresh=1 ;;
		--) shift; godot_args=("$@"); break ;;
		-*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
		*)
			if [ -n "$name" ]; then
				echo "Only one level at a time: got '$name' and '$1'." >&2
				exit 2
			fi
			name="$1"
			;;
	esac
	shift
done

if [ -z "$name" ]; then
	usage
	exit 0
fi

if ! scene="$(scene_for "$name")"; then
	echo "Unknown level '$name'." >&2
	usage >&2
	exit 2
fi

if ! GODOT_BIN="$(find_godot)"; then
	echo "Godot not found. Install Godot $EXPECTED_GODOT, or point GODOT at the binary:" >&2
	echo "  GODOT=/path/to/Godot scripts/run.sh $name" >&2
	exit 1
fi

version="$("$GODOT_BIN" --version 2>/dev/null | head -n 1 || true)"
case "$version" in
	"$EXPECTED_GODOT"*) ;;
	*) echo "Warning: this project targets Godot $EXPECTED_GODOT, found '${version:-unknown}'." >&2 ;;
esac

if [ "$fresh" -eq 1 ]; then
	echo "Clearing compiled compute shaders."
	clear_compiled_shaders
elif [ -d "$IMPORTED" ] && shaders_are_stale; then
	echo "Compute shaders are older than their sources; recompiling."
	clear_compiled_shaders
fi

if class_cache_is_stale \
	|| [ "$(count_compiled_shaders)" -lt "$(count_shader_sources)" ]; then
	import_project
fi

# play opens fullscreen, as players see it, unless asked for a window.
if [ "$name" = "play" ]; then
	windowed=0
	for arg in ${godot_args[@]+"${godot_args[@]}"}; do
		case "$arg" in
			--resolution | --windowed | -w | --maximized | -m | --fullscreen | -f) windowed=1 ;;
		esac
	done
	[ "$windowed" -eq 0 ] && godot_args=(--fullscreen ${godot_args[@]+"${godot_args[@]}"})
fi

echo "Running $name ($scene) with $GODOT_BIN"
exec "$GODOT_BIN" --path "$ROOT" "$scene" ${godot_args[@]+"${godot_args[@]}"}
