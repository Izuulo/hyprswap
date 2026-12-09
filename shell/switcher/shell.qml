// "Switching to …" overlay for `dots switch` (bin/dots). Run by dots, not by hand:
//   DOTS_MODE=out  fades in over every screen and stays until Hyprland exits
//   DOTS_MODE=in   starts covered, waits until a layer whose namespace matches DOTS_READY exists
//                  (the new shell's bar), then runs `dots confirm`, fades out and quits. This is the switch's
//                  watchdog: if nothing matches within DOTS_READY_TIMEOUT ms (20 s) and DOTS_PROFILE isn't
//                  DOTS_BASE, it says so and goes back to the base profile after 10 s (Esc stays)
// DOTS_TITLE = the profile's display name. Looks: the wallpaper faded to grey,
// "Switching to <name>" bottom left in Spotlight's font.
// Preview: DOTS_MODE=out DOTS_TITLE=Test DOTS_PREVIEW_MS=3000 qs -p shell/switcher/shell.qml
//   failure screen: DOTS_MODE=in DOTS_TITLE=Test DOTS_PROFILE=test DOTS_READY=nomatch DOTS_READY_TIMEOUT=1000
//                   DOTS_PREVIEW_MS=8000 qs -p shell/switcher/shell.qml   (a preview never switches)
import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

ShellRoot {
    id: root

    readonly property string mode: Quickshell.env("DOTS_MODE") ?? "out"
    readonly property string target: Quickshell.env("DOTS_TITLE") ?? ""
    readonly property string ready: Quickshell.env("DOTS_READY") ?? ""
    readonly property int previewMs: parseInt(Quickshell.env("DOTS_PREVIEW_MS") ?? "0") || 0
    readonly property string profile: Quickshell.env("DOTS_PROFILE") ?? ""
    readonly property string base: Quickshell.env("DOTS_BASE") ?? "yomichi"
    readonly property string baseTitle: Quickshell.env("DOTS_BASE_TITLE") ?? base
    readonly property string dots: Quickshell.env("DOTS_BIN") ?? (Quickshell.env("HOME") + "/.local/bin/dots")
    readonly property int readyTimeout: parseInt(Quickshell.env("DOTS_READY_TIMEOUT") ?? "0") || 20000
    property bool failed: false      // the new profile's shell never showed up
    property int countdown: 10
    readonly property string home: Quickshell.env("HOME")
    readonly property string wallpaper: "file://" + home + "/.cache/hypr-wallpaper-current"

    // covered: 1 = screens hidden behind the overlay. "in" starts covered, "out" fades to it.
    property real cover: mode === "in" ? 1 : 0
    property bool leaving: false
    Behavior on cover { NumberAnimation { duration: root.leaving ? 650 : 420; easing.type: Easing.OutCubic } }
    Component.onCompleted: if (mode === "out") cover = 1

    // Spotlight's text font (Settings > Appearance > Fonts), so this reads like Spotlight.
    property string font: "JetBrainsMono Nerd Font"
    FileView {
        path: root.home + "/.config/spotlight/settings.json"
        blockLoading: true
        printErrors: false
        onLoaded: { try { const f = JSON.parse(text()).appearance.font; if (f) root.font = f } catch (e) {} }
    }

    function leave() {
        if (leaving) return
        leaving = true
        cover = 0
        quitTimer.start()
    }
    Timer { id: quitTimer; interval: 750; onTriggered: Qt.quit() }
    Timer { running: root.previewMs > 0; interval: root.previewMs; onTriggered: root.leave() }

    function confirm() { if (previewMs === 0) Quickshell.execDetached([dots, "confirm"]) }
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
            if (root.previewMs === 0) Quickshell.execDetached([root.dots, "switch", root.base])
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
            WlrLayershell.namespace: "dots-switch"
            WlrLayershell.keyboardFocus: root.previewMs > 0 ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive   // swallow keys while switching (not in a preview)
            color: "transparent"

            Item {
                anchors.fill: parent
                opacity: root.cover
                focus: true
                Keys.onPressed: event => {
                    if (root.failed && event.key === Qt.Key_Escape) { root.stay(); event.accepted = true }
                }

                Rectangle { anchors.fill: parent; color: "#2a2a2a" }   // until the wallpaper loads
                Image {
                    id: wall
                    anchors.fill: parent
                    source: root.wallpaper
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: false
                    cache: false
                    visible: false
                }
                MultiEffect {   // the wallpaper in grey, a little darker so the text reads
                    anchors.fill: parent
                    source: wall
                    visible: wall.status === Image.Ready
                    saturation: -1.0
                    brightness: -0.18
                }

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
