// "Switching to …" overlay for `dots switch` (bin/dots). Run by dots, not by hand:
//   DOTS_MODE=out  fades in over every screen and stays until Hyprland exits
//   DOTS_MODE=in   starts covered, waits until a layer whose namespace matches DOTS_READY exists
//                  (the new shell's bar), max 10 s, then fades out and quits
// DOTS_TITLE = the profile's display name. Looks like the lock screen: blurred wallpaper, lock colours.
// Preview: DOTS_MODE=out DOTS_TITLE=Test DOTS_PREVIEW_MS=3000 qs -p shell/switcher/shell.qml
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
    readonly property string home: Quickshell.env("HOME")
    readonly property string wallpaper: "file://" + home + "/.cache/hypr-wallpaper-current"

    // covered: 1 = screens hidden behind the overlay. "in" starts covered, "out" fades to it.
    property real cover: mode === "in" ? 1 : 0
    property bool leaving: false
    Behavior on cover { NumberAnimation { duration: root.leaving ? 650 : 420; easing.type: Easing.OutCubic } }
    Component.onCompleted: if (mode === "out") cover = 1

    property var colors: ({ surface: "#131313", on_surface: "#e2e2e2", on_surface_variant: "#c6c6c6", primary: "#ffffff" })
    FileView {
        path: root.home + "/.config/quickshell/lockscreen/colors.json"
        blockLoading: true
        printErrors: false
        onLoaded: { try { root.colors = Object.assign({}, root.colors, JSON.parse(text())) } catch (e) {} }
    }

    function leave() {
        if (leaving) return
        leaving = true
        cover = 0
        quitTimer.start()
    }
    Timer { id: quitTimer; interval: 750; onTriggered: Qt.quit() }
    Timer { running: root.previewMs > 0; interval: root.previewMs; onTriggered: root.leave() }

    // "in": poll the layers for the new shell's bar, give it a beat to draw, then reveal.
    Timer {
        id: poll
        running: root.mode === "in" && !root.leaving
        interval: 250; repeat: true
        property int ticks: 0
        onTriggered: {
            ticks++
            if (ticks * interval >= 10000 || root.ready === "") { root.leave(); return }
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
    Timer { id: settle; interval: 700; onTriggered: root.leave() }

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

                Rectangle { anchors.fill: parent; color: root.colors.surface }
                Image {
                    id: wall
                    anchors.fill: parent
                    source: root.wallpaper
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: false
                    cache: false
                    visible: false
                }
                MultiEffect {
                    anchors.fill: parent
                    source: wall
                    visible: wall.status === Image.Ready
                    blurEnabled: true; blur: 1.0; blurMax: 64
                    brightness: -0.35
                    saturation: -0.1
                }

                Column {
                    anchors.centerIn: parent
                    spacing: 18
                    scale: 0.96 + 0.04 * root.cover
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.mode === "in" ? "Welcome to" : "Switching to"
                        color: root.colors.on_surface_variant
                        font { family: "JetBrainsMono Nerd Font"; pixelSize: 22; letterSpacing: 4; capitalization: Font.AllUppercase }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.target
                        color: root.colors.on_surface
                        font { pixelSize: 84; weight: Font.Light }
                    }
                    Row {   // three breathing dots
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 14
                        topPadding: 8
                        Repeater {
                            model: 3
                            Rectangle {
                                required property int index
                                width: 9; height: 9; radius: 4.5
                                color: root.colors.primary
                                SequentialAnimation on opacity {
                                    loops: Animation.Infinite
                                    PauseAnimation { duration: index * 180 }
                                    NumberAnimation { from: 0.2; to: 1; duration: 420; easing.type: Easing.InOutSine }
                                    NumberAnimation { from: 1; to: 0.2; duration: 420; easing.type: Easing.InOutSine }
                                    PauseAnimation { duration: (2 - index) * 180 }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
