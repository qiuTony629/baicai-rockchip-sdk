// Keep a labelled keyboard button directly on each panel. Tray auto-hide rules
// must not make the board's touch keyboard inaccessible.
var panelList = panels();
var keyboardPlugin = "org.kde.plasma.manage-inputmethod";
for (var i = 0; i < panelList.length; ++i) {
    var panel = panelList[i];
    var widgets = panel.widgets();
    var hasKeyboard = false;
    for (var j = 0; j < widgets.length; ++j) {
        var widget = widgets[j];
        if (widget.type === keyboardPlugin) {
            hasKeyboard = true;
        }
        if (widget.type === "org.kde.plasma.systemtray") {
            widget.currentConfigGroup = [];
            var trayId = widget.readConfig("SystrayContainmentId", 0);
            var tray = trayId ? desktopById(trayId) : null;
            if (tray) {
                tray.currentConfigGroup = ["General"];
                var shown = tray.readConfig("shownItems", []);
                var hidden = tray.readConfig("hiddenItems", []);
                var index = shown.indexOf(keyboardPlugin);
                if (index >= 0) {
                    shown.splice(index, 1);
                }
                if (hidden.indexOf(keyboardPlugin) < 0) {
                    hidden.push(keyboardPlugin);
                }
                tray.writeConfig("shownItems", shown);
                tray.writeConfig("hiddenItems", hidden);
            }
        }
    }
    if (!hasKeyboard) {
        panel.addWidget(keyboardPlugin);
    }
}
