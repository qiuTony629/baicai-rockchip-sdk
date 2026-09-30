from pathlib import Path
import subprocess

targets = list(Path('/usr/lib').glob('*/maliit/keyboard2/qml/Keyboard.qml'))
assert len(targets) == 1, 'Expected exactly one installed Maliit keyboard QML tree'
target = targets[0]
original = Path(str(target) + '.distrib')
source = (original if original.exists() else target).read_text()
marker = '                    KeyboardContainer {\n                        id: keypad'
margin = 'anchors.topMargin: wordRibbon.visible ? 0 : Device.top_margin'
assert source.count(marker) == 1 and source.count(margin) == 1
button = '''                    // LubanCat: a visible alternative to the swipe-to-hide gesture.
                    Button {
                        id: lubancatHideKeyboard
                        objectName: "lubancatHideKeyboard"
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.rightMargin: Device.gu(1)
                        width: Device.gu(14)
                        height: Device.gu(6)
                        z: 10
                        text: "收起 ⌄"
                        font.pixelSize: Device.gu(2)
                        focusPolicy: Qt.NoFocus
                        onClicked: {
                            MaliitGeometry.shown = false
                            Qt.callLater(function() { Keyboards.KWinVirtualKeyboard.active = false; })
                        }
                    }

'''
patched = source.replace('import MaliitKeyboard 2.0', 'import MaliitKeyboard 2.0\nimport org.kde.plasma.workspace.keyboardlayout 1.0 as Keyboards').replace(marker, button + marker).replace(
    margin,
    'anchors.topMargin: (wordRibbon.visible ? 0 : Device.top_margin) + lubancatHideKeyboard.height + Device.gu(0.5)'
)
if not original.exists():
    subprocess.run(['dpkg-divert', '--local', '--add', '--rename',
                    '--divert', str(original), str(target)], check=True)
target.write_text(patched)
print('Installed persistent Maliit hide button; original retained at', original)

tray = Path('/usr/share/plasma/plasmoids/org.kde.plasma.manage-inputmethod/contents/ui/manage-inputmethod.qml')
tray_original = Path(str(tray) + '.distrib')
tray_source = (tray_original if tray_original.exists() else tray).read_text()
begin = tray_source.index('    Plasmoid.onActivated: {')
end = tray_source.index('    Plasmoid.preferredRepresentation:', begin)
tray_patched = tray_source[:begin] + '''    Plasmoid.onActivated: {
        if (!Keyboards.KWinVirtualKeyboard.available) {
            root.action_settings()
        } else if (Keyboards.KWinVirtualKeyboard.visible) {
            Keyboards.KWinVirtualKeyboard.active = false
        } else {
            Keyboards.KWinVirtualKeyboard.enabled = true
            Keyboards.KWinVirtualKeyboard.active = false
            Keyboards.KWinVirtualKeyboard.forceActivate()
        }
    }
''' + tray_source[end:]
# A fixed touch panel may never enter Kirigami's tablet mode. Keep the action
# visible when idle, on non-text clients, and while the keyboard is showing.
tablet_status = 'status: Kirigami.Settings.tabletMode ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.PassiveStatus'
touch_status = 'status: Kirigami.Settings.hasTransientTouchInput ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.PassiveStatus'
assert tray_patched.count(tablet_status) == 2 and tray_patched.count(touch_status) == 1
tray_patched = tray_patched.replace(tablet_status, 'status: PlasmaCore.Types.ActiveStatus').replace(
    touch_status, 'status: PlasmaCore.Types.ActiveStatus'
)
compact_begin = tray_patched.index('    Plasmoid.compactRepresentation:')
compact_end = tray_patched.index('    Component.onCompleted:', compact_begin)
tray_patched = tray_patched[:compact_begin] + '''    Plasmoid.compactRepresentation: PlasmaComponents3.Button {
        Layout.minimumWidth: PlasmaCore.Units.gridUnit * 3
        Layout.preferredWidth: PlasmaCore.Units.gridUnit * 3
        text: "键盘"
        focusPolicy: Qt.NoFocus
        checked: Keyboards.KWinVirtualKeyboard.visible
        Accessible.name: "显示或收起屏幕键盘"
        onClicked: Plasmoid.activated()
    }

''' + tray_patched[compact_end:]
if not tray_original.exists():
    subprocess.run(['dpkg-divert', '--local', '--add', '--rename', '--divert', str(tray_original), str(tray)], check=True)
tray.write_text(tray_patched)

lock = Path('/usr/share/plasma/look-and-feel/org.kde.breeze.desktop/contents/components/VirtualKeyboard_wayland.qml')
lock_original = Path(str(lock) + '.distrib')
lock_source = (lock_original if lock_original.exists() else lock).read_text()
old = '''    onActivatedChanged: if (activated) {
        Keyboards.KWinVirtualKeyboard.enabled = true
    }'''
new = '''    onActivatedChanged: {
        if (activated) {
            Keyboards.KWinVirtualKeyboard.enabled = true
            Keyboards.KWinVirtualKeyboard.forceActivate()
        } else {
            Keyboards.KWinVirtualKeyboard.active = false
        }
    }'''
assert old in lock_source
if not lock_original.exists():
    subprocess.run(['dpkg-divert', '--local', '--add', '--rename', '--divert', str(lock_original), str(lock)], check=True)
lock.write_text(lock_source.replace(old, new))
print('Installed consistent desktop and lock-screen show/hide actions.')
