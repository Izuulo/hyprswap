// "Switching to …" overlay for `kigae switch` (bin/kigae). Run by kigae, not by hand:
//   KIGAE_MODE=out  fades in over every screen and stays until Hyprland exits
//   KIGAE_MODE=in   starts covered, waits until a layer whose namespace matches KIGAE_READY exists
//                  (the new shell's bar), then runs `kigae confirm`, fades out and quits. This is the switch's
//                  watchdog: if nothing matches within KIGAE_READY_TIMEOUT ms (20 s) and KIGAE_PROFILE isn't
//                  KIGAE_BASE, it says so and goes back to the base profile after 10 s (Esc stays)
// KIGAE_TITLE = the profile's display name. Looks: the windows fly off (kigae fly_away), the live
// wallpaper shows under kitty's tint, "Switching to <name>" bottom left in Spotlight's font.
// Preview: KIGAE_MODE=out KIGAE_TITLE=Test KIGAE_PREVIEW_MS=3000 qs -p share/kigae/switcher/shell.qml
//   failure screen: KIGAE_MODE=in KIGAE_TITLE=Test KIGAE_PROFILE=test KIGAE_READY=nomatch KIGAE_READY_TIMEOUT=1000
//                   KIGAE_PREVIEW_MS=8000 qs -p share/kigae/switcher/shell.qml   (a preview never switches)
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    readonly property string mode: Quickshell.env("KIGAE_MODE") ?? "out"
    readonly property string target: Quickshell.env("KIGAE_TITLE") ?? ""
    readonly property string ready: Quickshell.env("KIGAE_READY") ?? ""
    readonly property int previewMs: parseInt(Quickshell.env("KIGAE_PREVIEW_MS") ?? "0") || 0
    readonly property string profile: Quickshell.env("KIGAE_PROFILE") ?? ""
    readonly property string base: Quickshell.env("KIGAE_BASE") ?? "home"
    readonly property string baseTitle: Quickshell.env("KIGAE_BASE_TITLE") ?? base
    readonly property string kigae: Quickshell.env("KIGAE_BIN") ?? (Quickshell.env("HOME") + "/.local/bin/kigae")
    readonly property int readyTimeout: parseInt(Quickshell.env("KIGAE_READY_TIMEOUT") ?? "0") || 20000
    property bool failed: false      // the new profile's shell never showed up
    property int countdown: 10
    readonly property string home: Quickshell.env("HOME")

    // Hyprland fades the layer in and out, blur included (layer rule "kigae-switch", animation fade), so the
    // overlay is drawn at full strength and leaving just quits.
    property bool leaving: false

    // Spotlight's text font (Settings > Appearance > Fonts), so this reads like Spotlight.
    property string font: "JetBrainsMono Nerd Font"
    FileView {
        path: root.home + "/.config/spotlight/settings.json"
        blockLoading: true
        printErrors: false
        onLoaded: { try { const f = JSON.parse(text()).appearance.font; if (f) root.font = f } catch (e) {} }
    }

    // kitty's background colour and opacity (~/.config/kitty: matugen-colors.conf, kitty.conf)
    property color tint: "#131313"
    property real tintOpacity: 0.82
    FileView {
        path: root.home + "/.config/kitty/matugen-colors.conf"
        blockLoading: true
        printErrors: false
        onLoaded: { const m = text().match(/^background\s+(#[0-9a-fA-F]{6})/m); if (m) root.tint = m[1] }
    }
    FileView {
        path: root.home + "/.config/kitty/kitty.conf"
        blockLoading: true
        printErrors: false
        onLoaded: { const m = text().match(/^background_opacity\s+([0-9.]+)/m); if (m) root.tintOpacity = parseFloat(m[1]) }
    }

    function leave() {
        if (leaving) return
        leaving = true
        Qt.quit()
    }
    Timer { running: root.previewMs > 0; interval: root.previewMs; onTriggered: root.leave() }

    function confirm() { if (previewMs === 0) Quickshell.execDetached([kigae, "confirm"]) }
    function fail() {
        if (profile === "" || profile === base) { confirm(); leave(); return }   // nothing to go back to
        failed = true
        backTimer.start()
    }
    function stay() { backTimer.stop(); confirm(); leave() }
    Timer {
        id: backTimer
        interval: 1000; repeat: true
        onTriggered: {
            if (--root.countdown > 0) return
            stop()
            if (root.previewMs === 0) Quickshell.execDetached([root.kigae, "switch", root.base])
            giveUp.start()   // the switch exits Hyprland; if it was refused (no session loop), uncover anyway
        }
    }
    Timer {
        id: giveUp
        interval: root.previewMs > 0 ? 0 : 5000
        onTriggered: { root.failed = false; root.leave() }
    }

    // "in": poll the layers for the new shell's bar, give it a beat to draw, then reveal.
    Timer {
        id: poll
        running: root.mode === "in" && !root.leaving
        interval: 250; repeat: true
        property int ticks: 0
        onTriggered: {
            ticks++
            if (root.ready === "") { root.confirm(); root.leave(); return }
            if (ticks * interval >= root.readyTimeout) { running = false; root.fail(); return }
            if (!layers.running) layers.running = true
        }
    }
    Process {
        id: layers
        command: ["hyprctl", "layers", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const re = new RegExp(root.ready)
                    const mons = JSON.parse(text)
                    for (const m in mons)
                        for (const lvl in mons[m].levels)
                            for (const l of mons[m].levels[lvl])
                                if (re.test(l.namespace)) { poll.running = false; settle.start(); return }
                } catch (e) {}
            }
        }
    }
    Timer { id: settle; interval: 700; onTriggered: { root.confirm(); root.leave() } }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "kigae-switch"
            WlrLayershell.keyboardFocus: root.previewMs > 0 ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive   // swallow keys while switching (not in a preview)
            color: "transparent"

            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: event => {
                    if (root.failed && event.key === Qt.Key_Escape) { root.stay(); event.accepted = true }
                }

                // kitty's tint over the live wallpaper (image or video): the windows have flown off (kigae fly_away),
                // and Hyprland blurs this layer like a kitty window (layer rule "kigae-switch").
                Rectangle { anchors.fill: parent; color: root.tint; opacity: root.tintOpacity }

                Column {
                    anchors { left: parent.left; bottom: parent.bottom; leftMargin: 56; bottomMargin: 48 }
                    spacing: 6
                    Text {
                        text: root.failed ? root.target + " didn't start" : "Switching to " + root.target
                        color: "#f2f2f2"
                        font { family: root.font; pixelSize: 26 }
                    }
                    Text {
                        visible: root.failed
                        text: "Going back to " + root.baseTitle + " in " + root.countdown + " s  ·  Esc stays here"
                        color: "#c8c8c8"
                        font { family: root.font; pixelSize: 16 }
                    }
                }
            }
        }
    }
}
