import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "WheelModel.js" as WheelModel

// OmaWheel — weapon-wheel style menu for the Omarchy shell.
//
// RDR-style drill-in wheel that auto-populates from the same sources as
// the built-in omarchy.menu: default omarchy-menu.jsonc + user extension,
// same when:/checked: guards, same providers (apps native + fonts +
// power-profiles). One ring per level; hub goes back, wedge click
// descends or runs. Point + click, arrows + Enter fallback, type-to-filter
// search, destructive confirm, launch pulse, recents, custom image icons,
// and a graphical editor for the user file.
//
// Summon: omarchy-shell shell summon oma.wheel '{"menu":"root"}'
// Routes accept ids (system, setup.power) or aliases (power, settings).
// Editor: omarchy-shell shell summon oma.wheel '{"edit":true}'
//
// Contains code adapted from Omarchy's built-in menu plugin
// (shell/plugins/menu/Menu.qml, https://github.com/omacom/omarchy).
// Omarchy is licensed under the MIT License:
// Copyright (c) David Heinemeier Hansson
// Omarchy's original MIT copyright and permission notice are retained
// in the LICENSE file.

Item {
  id: root

  // Injected by omarchy-shell when this plugin is summoned.
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null
  // Providers can enumerate before the host injects `shell`; once it lands,
  // decide whether the private icon index is needed (see refreshIconIndex).
  onShellChanged: if (root.shell) root.refreshIconIndex()

  // ---- lifecycle (standard menu plugin surface) ----
  function open(payloadJson) {
    var payload = ({})
    try { payload = JSON.parse(payloadJson || "{}") } catch (e) { payload = ({}) }
    if (payload.edit === true) { root.openEditor(); return }
    if (payload.mode === "keybindings") { root.openKeybindings(); return }
    if (payload.mode === "select" || payload.mode === "input") { root.openDmenu(payload); return }
    root.openRoute(payload.initialMenu || payload.menu || "root")
  }
  function close() { root.cancel() }
  function refresh() {
    defaultMenuFile.reload()
    userMenuFile.reload()
    root.refreshKeybindings()
    return "ok"
  }
  function ping() { return "ok" }

  function debugOpenState() {
    return JSON.stringify({
      mode: root.mode,
      opened: root.opened,
      rowsLoaded: root.rowsLoaded,
      dmenuActive: root.dmenuActive,
      dmenuRows: root.dmenuRows.length,
      dmenuOptions: root.dmenuOptions.length,
      dmenuMultiple: root.dmenuMultiple,
      dmenuOnChange: root.dmenuOnChange.length,
      dmenuSelected: root.dmenuSelected.length,
      dmenuChangeKey: root.dmenuChangeKey,
      query: root.dmenuQuery,
      requestActive: root.requestActive,
      selectionFile: root.selectionFile,
      doneFile: root.doneFile,
      menuT: root.menuT,
      wheelSize: root.wheelSize,
      currentRows: root.currentRows.length,
      panelVisible: panel.visible,
      panelWidth: panel.width,
      panelHeight: panel.height,
      scrim: String(root.scrim),
      rows: root.currentRows.map(function(r) { return r.id + "|" + r.label + "|" + r.icon })
    })
  }

  // No-UI diagnostic for the apps provider chain. Callable via:
  // omarchy-shell shell call oma.wheel debugApps x
  function debugApps() {
    var preLoaded = !!(root.providersLoaded && root.providersLoaded["apps"])
    var preRunning = providerProc.running
    root.loadProviderForMenu("apps")
    var libCount = -1
    var libError = ""
    try {
      libCount = root.appLibrary ? root.appLibrary.sortedEntries("").length : -2
    } catch (e) { libError = String(e && e.message ? e.message : e) }
    var appsRows = 0
    var appsCats = 0
    for (var i = 0; i < root.itemOrder.length; i++) {
      var e = root.item(root.itemOrder[i])
      if (!e) continue
      var underApps = e.parent === "apps" || WheelModel.isDescendantOf(root.items, e.id, "apps")
      if (!underApps) continue
      if (e.kind === "app") appsRows++
      else if (e.kind === "menu" && e.parent === "apps") appsCats++
    }
    return JSON.stringify({
      rowsLoaded: root.rowsLoaded,
      activeMenu: root.activeMenu,
      pendingRoute: root.pendingRoute,
      itemOrder: root.itemOrder.length,
      shellNull: !root.shell,
      shellInRoot: ("shell" in root),
      manifestNull: !root.manifest,
      omarchyPath: String(root.omarchyPath || ""),
      shellPluginId: root.shell ? String(root.shell.pluginId || "?") : "",
      appLibraryNull: !root.appLibrary,
      appLibraryUndefined: root.shell ? (typeof root.shell.appLibrary === "undefined") : "n/a",
      libEntries: libCount,
      libError: libError,
      appsRows: appsRows,
      appsCats: appsCats,
      appsEntryProvider: String((root.item("apps") || {}).provider || ""),
      recentCount: root.recentEntries.length,
      recentEntries: root.recentEntries,
      recentMenuPresent: !!root.items["recent"],
      iconIndexSize: Object.keys(root.iconIndex || {}).length,
      iconIndexScanned: root.iconIndexScanned,
      iconIndexGraceElapsed: root.iconIndexGraceElapsed,
      hiddenConfigured: Object.keys(root.configuredHiddenEntryIds || {}).length,
      hiddenDesktop: Object.keys(root.desktopHiddenEntryIds || {}).length,
      procRunning: providerProc.running,
      appsProviderLoaded: !!(root.providersLoaded && root.providersLoaded["apps"]),
      appsPreLoaded: preLoaded,
      appsPreRunning: preRunning,
      appsPostRunning: providerProc.running,
      appsScanner: root.appsScannerPath(),
      userRawKeys: Object.keys(root.userRawItems || {}),
      userCount: (root.userMenuItems || []).length,
      hasTestItem: !!root.items["test-item"],
      learnWhen: String((root.items["learn"] || {}).when || ""),
      defaultCount: (root.defaultMenuItems || []).length,
      ringIds: root.currentRows.map(function(r) { return r && r.id }),
      appsWhen: String((root.items["apps"] || {}).when || ""),
      whenFalse: Object.keys(root.whenResults || {}).filter(function(k) { return root.whenResults[k] === false }),
      eventLog: root.eventLog
    })
  }

  // ---- menu data (mirrors omarchy.menu sources) ----
  property string defaultMenuPath: omarchyPath + "/default/omarchy/omarchy-menu.jsonc"
  property string userMenuPath: Quickshell.env("HOME") + "/.config/omarchy/extensions/omarchy-menu.jsonc"
  property var defaultMenuItems: []
  property var userMenuItems: []
  property bool defaultReported: false
  property bool userReported: false
  property bool opened: false
  property bool rowsLoaded: false
  property string activeMenu: "root"
  property var items: ({})
  property var itemOrder: []
  property var navStack: []
  property var providersLoaded: ({})
  property var providerQueue: []
  property int providerRevision: 0
  property var whenResults: ({})
  property var checkedResults: ({})
  property var disabledResults: ({})
  property bool guardsPending: false

  // ---- dmenu surface (select / input) + keybindings list ----
  // The stock menu owns omarchy-menu-select/input/keybindings. A clone that
  // replaces it has to answer the same payloads or every caller of those
  // helpers (input methods, broadcast, typing setup, SUPER+K) falls back to
  // a missing menu. The wheel stays the default mode; this is a plain list
  // rendered from the same theme tokens, never a change to the wheel itself.
  property string mode: "menu"
  readonly property bool dmenuActive: mode === "select" || mode === "input" || mode === "keybindings"
  property string dmenuPrompt: ""
  property var dmenuOptions: []
  property string dmenuQuery: ""
  property var dmenuRows: []
  property int dmenuIndex: 0
  property bool dmenuMultiple: false
  property var dmenuSelected: []
  // What the last confirmed --on-change applied; a failed change returns here.
  property var dmenuSaved: []
  property string dmenuChangeKey: ""
  property var dmenuOnChange: []
  property string selectionFile: ""
  property string doneFile: ""
  property int dmenuWidth: 300
  property int dmenuMaxHeight: 0
  property bool requestActive: false
  property int requestSerial: 0
  property int applySerial: 0
  property string keybindingsRaw: ""
  property var keybindingsEntries: []
  property var keybindingsOptions: []
  property bool keybindingsLoaded: false
  property bool keybindingsRefreshPending: false
  // Edits made through the key handler (Backspace, Ctrl+U, Esc) have to reach
  // the text input too; IME/typed edits already arrive from the input.
  onDmenuQueryChanged: if (dmenuFilterInput && dmenuFilterInput.text !== dmenuQuery) dmenuFilterInput.text = dmenuQuery

  // ---- wheel state ----
  property int hoveredIndex: -1
  property int wheelSerial: 0
  property var currentRows: []
  // Wheel design style: "rdr2" (default segmented pie) or "witcher3" (hexagonal medallion nodes).
  property string wheelDesign: "rdr2"
  // Type-to-filter: dim non-matches, snap hover to the best ring match,
  // show the global (deep) best match in the hub for Enter-to-launch.
  property string filterText: ""
  property var ringMatchMap: ({})
  property var bestGlobal: null
  property int matchCount: 0
  property bool confirmOpen: false
  property var confirmTarget: null
  property bool launchFlashing: false
  property string launchLabel: ""
  // Press + launch animation state. pressedIndex flashes the wedge sector
  // and pops its icon; shockT drives the expanding launch shockwave.
  property int pressedIndex: -1
  property real shockT: 0
  // Menu-change transition driver (0→1). Geometry + hub read it for an
  // island-style settle on drill-in / back / fresh open (see menuAnim).
  property real menuT: 1
  // ---- wheel editor (edits the USER extension file only, never defaults) ----
  property bool editorOpen: false
  property bool editorPending: false
  property string editorMenu: "root"
  property var userRawItems: ({})
  property var defaultIds: ({})
  property bool editorFormOpen: false
  property string editorEditingId: ""
  property bool editorLockKind: false
  property bool editorIsActionForm: true
  property string editorError: ""
  readonly property var appLibrary: root.shell ? root.shell.appLibrary : null

  // Theme-conscious surfaces: every color comes from the central
  // [menu] section via Color.qml, geometry from Style tokens.
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property color scrim: Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  property color selectedBorder: Commons.Color.menu.selectedBorder
  property color accent: Commons.Color.accent
  // Hover fill: the theme's selected-background hue at wheel opacity.
  // (The stock-selected roles compose to near-transparent on some
  // themes, which made hover look like it vanished.) Stays theme-driven:
  // switching themes re-tints the wheel with no code change.
  property color selectionFill: Util.alpha(Commons.Color.flatColor(Commons.Color.pick("menu.selected-background", "#003e50"), "#003e50"), 0.85)

  // Content color on top of a fill. No theme token exists for "text on
  // fill", so pick whichever of background/foreground contrasts more
  // (WCAG-style ratio). A fixed light/dark assumption breaks on light
  // themes, where foreground itself is dark. Adapts to any theme.
  function luminance(c) {
    return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
  }
  function contentOn(fill) {
    var lf = root.luminance(fill)
    var lb = root.luminance(root.background)
    var lt = root.luminance(root.foreground)
    var cb = (Math.max(lf, lb) + 0.05) / (Math.min(lf, lb) + 0.05)
    var ct = (Math.max(lf, lt) + 0.05) / (Math.min(lf, lt) + 0.05)
    return cb > ct ? root.background : root.foreground
  }
  property int cornerRadius: Style.cornerRadius

  // Ring geometry (logical px via Style.space so themes scale it).
  readonly property int hubRadius: Style.space(128)
  // Gap between wedges and between wedges and hub, in logical px. The
  // angular wedge gap is derived from this so both read the same size.
  readonly property int wedgeGap: Style.space(10)
  readonly property int wheelRadius: Style.space(250)
  // Icons ride mid-ring, centered between hub and rim, in a box that
  // leaves breathing room on both sides of the wedge band. Dense rings
  // (>12 wedges, e.g. Graphics) step the box down so icons stop touching.
  // Boxes are sized to fill the band: inner edge stays clear of the hub
  // (128) and the outer edge clear of the rim (250) at mid-ring R 189.
  readonly property int ringCount: root.currentRows.length
  readonly property int iconBox: root.ringCount > 12 ? Style.space(56) : (root.ringCount > 8 ? Style.space(68) : Style.space(88))
  readonly property int iconRingR: (hubRadius + wheelRadius) / 2
  readonly property int wheelSize: (wheelRadius + Style.space(48)) * 2

  function item(id) { return root.items[id] || null }

  // Wedge path only (no style): shared by the base + highlight canvases.
  // Split-canvas idea from signaldirective/radial-menu (WTFPL) — hover
  // repaints one segment instead of the whole pie. Visuals unchanged.
  function traceWedge(ctx, cx, cy, i, n) {
    var step = Math.PI * 2 / n
    // Angular gap sized to read the same as the radial hub gap at mid-ring;
    // capped to a slice fraction so dense rings keep viable wedges.
    var gap = Math.min(step * 0.12, root.wedgeGap / root.iconRingR)
    var inner = root.hubRadius + root.wedgeGap
    var a0 = -Math.PI / 2 - step / 2 + i * step + gap / 2
    var a1 = -Math.PI / 2 - step / 2 + (i + 1) * step - gap / 2
    ctx.beginPath()
    ctx.arc(cx, cy, root.wheelRadius, a0, a1, false)
    ctx.arc(cx, cy, inner, a1, a0, true)
    ctx.closePath()
  }

  function resolveRoute(input) {
    return WheelModel.resolveRoute(root.items, root.itemOrder, input)
  }

  // Non-kept instances are born empty: FileViews populate async AFTER
  // the host delivers open(). A route requested before rowsLoaded would
  // fall back to root, so stash it and open once the merge lands.
  property string pendingRoute: ""
  // Deep links into provider-generated submenus (apps categories, fonts)
  // can't resolve until that provider's enumeration lands. Retry them on
  // every provider merge; each merge is finite so this always terminates.
  property string pendingProviderRoute: ""
  property var eventLog: []

  function traceEvent(msg) {
    var log = root.eventLog.concat([Date.now() + " " + msg])
    if (log.length > 12) log = log.slice(log.length - 12)
    root.eventLog = log
  }

  function openRoute(initialMenu) {
    root.disarmLaunchExit()
    root.traceEvent("openRoute in=" + String(initialMenu) + " rowsLoaded=" + root.rowsLoaded)
    if (!root.rowsLoaded) {
      root.pendingRoute = String(initialMenu || "root")
      root.opened = true
      return "ok"
    }
    root.pendingRoute = ""
    root.pendingProviderRoute = ""
    var id = root.resolveRoute(initialMenu)
    var entry = root.items[id]
    if (entry && entry.kind === "action" && entry.action) {
      root.recordEntryLaunch(entry)
      root.cancel()
      root.runAction(entry.action)
      return "ok"
    }
    if (entry && entry.kind === "link" && entry.target) id = entry.target
    if (!root.item(id)) {
      if (id !== "root") {
        root.pendingProviderRoute = String(initialMenu || "")
        var kicked = root.loadAncestorProviders(root.pendingProviderRoute)
        // The kick above can complete synchronously (DesktopEntries path):
        // enumeration merges rows and the nested retry opens the target
        // before this call resumes. Consumed pending proves it — returning
        // early so the lines below don't clobber the target with root.
        if (!root.pendingProviderRoute) return "ok"
        // Nothing kicked (no unloaded provider on the path): clear the
        // pending retry, otherwise every later merge re-roots the wheel
        // chasing an id that will never exist.
        if (!kicked) root.pendingProviderRoute = ""
      }
      id = "root"
    }
    root.traceEvent("openRoute resolved=" + id)
    root.openExistingMenu(id)
    return "ok"
  }

  // Kick off enumeration for static provider menus on the path to an
  // unresolved deep link (e.g. "apps" for "apps.graphics"), so the merge
  // that creates the target actually happens. Returns whether anything was
  // kicked; the caller clears a pending retry nobody is working to fulfill.
  function loadAncestorProviders(route) {
    var started = false
    var parts = String(route || "").split(".")
    var prefix = ""
    for (var i = 0; i < parts.length - 1; i++) {
      prefix = prefix ? prefix + "." + parts[i] : parts[i]
      var entry = root.item(prefix)
      if (entry && entry.provider && !root.providersLoaded[prefix]) {
        root.loadProviderForMenu(prefix)
        started = true
      }
    }
    return started
  }

  function retryPendingProviderRoute() {
    if (!root.opened || !root.pendingProviderRoute) return
    var pr = root.pendingProviderRoute
    root.pendingProviderRoute = ""
    root.traceEvent("retry provider route " + pr)
    root.openRoute(pr)
  }

  function openExistingMenu(id) {
    root.traceEvent("openExistingMenu id=" + id)
    // Bump the serial so a late dmenu result write cannot close this session.
    root.requestSerial += 1
    var chain = []
    var cursor = root.item(id)
    var guard = 0
    while (cursor && cursor.parent && cursor.parent !== "" && guard < 32) {
      if (cursor.parent !== "root") {
        var parentEntry = root.item(cursor.parent)
        if (!parentEntry) break
        chain.unshift(cursor.parent)
        cursor = parentEntry
      } else break
      guard++
    }
    root.navStack = chain
    root.activeMenu = id
    root.hoveredIndex = -1
    root.pressedIndex = -1
    root.mode = "menu"
    root.requestActive = false
    root.selectionFile = ""
    root.doneFile = ""
    root.dmenuQuery = ""
    root.dmenuRows = []
    root.evaluateGuards()
    root.opened = true
    root.rebuildWheel()
    root.invalidateVolatileProvider(id)
    root.loadProviderForMenu(id)
    if (root.appLibrary) root.appLibrary.refreshIcons()
    root.wheelSerial++
    // Snap back so the morph is always visible (restarting an animation
    // already at its target would render nothing).
    root.menuT = 0
    menuAnim.restart()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  // ---- dmenu / keybindings surface ----
  // Row height mirrors the wheel's theme-driven sizing rather than a fixed
  // pixel value, so the list matches whatever the theme does.
  readonly property int dmenuRowHeight: Math.max(Style.space(36), Style.font.body + Style.space(14))

  function dmenuRowsHeight() {
    var count = root.dmenuRows.length
    var height = count * root.dmenuRowHeight
    var cap = root.dmenuMaxHeight > 0 ? Style.space(root.dmenuMaxHeight) : Style.space(420)
    return Math.min(height, cap)
  }

  function dmenuCardHeight() {
    var base = Style.space(18) * 2 + Style.font.heading + Style.space(8) + Style.space(36)
    if (root.mode !== "input") base += Style.space(10) + root.dmenuRowsHeight()
    return base
  }

  function rebuildDmenuRows() {
    if (root.mode === "input") {
      root.dmenuRows = []
      return
    }

    var rows = []
    // A multi-select with --on-change applies each toggle immediately, so it
    // needs no Apply row. Without --on-change the list is committed whole.
    if (root.dmenuMultiple && root.dmenuOnChange.length === 0) {
      rows.push({
        itemId: "dmenu.apply",
        label: Commons.I18n.t("common.apply", "Apply"),
        detail: Commons.I18n.tn("menu.selectedCount", root.dmenuSelected.length, "%1 selected")
          .arg(Commons.I18n.formatNumber(root.dmenuSelected.length)),
        icon: "",
        kind: "apply",
        value: ""
      })
    }

    var query = root.dmenuQuery.trim().toLowerCase()
    for (var i = 0; i < root.dmenuOptions.length; i++) {
      // An option is "<label>", "<glyph>\t<label>", or
      // "<glyph>\t<label>\t<subtext>". The glyph never returns with the
      // selection; the subtext renders under the label, filters alongside it,
      // and returns with the selection as a stable key for same-named rows.
      var parts = String(root.dmenuOptions[i] || "").split("\t")
      var icon = parts.length > 1 ? parts.shift() : ""
      var label = parts.shift() || ""
      var detail = parts.join("\t")
      if (query && label.toLowerCase().indexOf(query) < 0
          && detail.toLowerCase().indexOf(query) < 0) continue
      var value = WheelModel.dmenuValue(root.dmenuOptions[i])
      rows.push({
        itemId: "dmenu." + i,
        label: label,
        detail: detail,
        icon: root.dmenuMultiple ? (root.dmenuSelected.indexOf(value) !== -1 ? "✓" : "○") : icon,
        kind: "dmenu",
        value: value
      })
    }

    root.dmenuRows = rows
    if (root.dmenuIndex >= rows.length) root.dmenuIndex = Math.max(0, rows.length - 1)
    if (root.dmenuIndex < 0) root.dmenuIndex = 0
    Qt.callLater(function() {
      if (dmenuList) dmenuList.positionViewAtIndex(root.dmenuIndex, ListView.Contain)
    })
  }

  function updateDmenuChecks() {
    root.rebuildDmenuRows()
  }

  function stepDmenu(delta) {
    var count = root.dmenuRows.length
    if (count === 0) return
    root.dmenuIndex = ((root.dmenuIndex + delta) % count + count) % count
    Qt.callLater(function() {
      if (dmenuList) dmenuList.positionViewAtIndex(root.dmenuIndex, ListView.Contain)
    })
  }

  function activateDmenuRow(index) {
    var picked = root.dmenuRows[index]
    if (!picked) return

    if (root.mode === "keybindings") {
      var kbEntry = root.keybindingsEntries[Number(picked.itemId.substring(6))]
      root.applySerial = root.requestSerial
      root.opened = false
      root.dmenuQuery = ""
      root.mode = "menu"
      if (kbEntry && kbEntry.dispatcher)
        Util.execArgv(["omarchy-menu-keybindings", "--dispatch", kbEntry.dispatcher, kbEntry.arg])
      return
    }

    if (root.dmenuMultiple) {
      if (picked.itemId === "dmenu.apply") {
        root.applyDmenuSelection(JSON.stringify(WheelModel.dmenuSelections(root.dmenuOptions, root.dmenuSelected)))
        return
      }
      var optionIndex = Number(picked.itemId.substring(6))
      var value = WheelModel.dmenuValue(root.dmenuOptions[optionIndex])
      var selected = WheelModel.toggleDmenuSelection(selectionProc.requestedSelection(), value)
      if (root.dmenuOnChange.length > 0) {
        selectionProc.enqueue(selected)
      } else {
        root.dmenuSelected = selected
        root.updateDmenuChecks()
      }
      return
    }

    root.applyDmenuSelection(picked.detail ? picked.label + "\t" + picked.detail : picked.label)
  }

  function activateDmenu() {
    if (root.mode === "input") {
      root.applyDmenuSelection(root.dmenuQuery)
      return
    }
    if (root.dmenuRows.length > 0) root.activateDmenuRow(root.dmenuIndex)
  }

  function handleDmenuKey(event) {
    if (event.key === Qt.Key_Escape) {
      if (root.dmenuQuery) {
        root.dmenuQuery = ""
        root.rebuildDmenuRows()
      } else {
        root.cancel()
      }
      event.accepted = true
      return
    }
    if (Util.editsFilter(event, root.dmenuQuery)) {
      root.dmenuQuery = Util.editedFilter(event, root.dmenuQuery)
      root.rebuildDmenuRows()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Up) { root.stepDmenu(-1); event.accepted = true; return }
    if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) { root.stepDmenu(1); event.accepted = true; return }
    if (event.key === Qt.Key_PageUp) { root.stepDmenu(-6); event.accepted = true; return }
    if (event.key === Qt.Key_PageDown) { root.stepDmenu(6); event.accepted = true; return }
    if (event.key === Qt.Key_Backspace && !root.dmenuQuery) { root.cancel(); event.accepted = true; return }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { root.activateDmenu(); event.accepted = true; return }
  }

  function applyDmenuSelection(value) {
    root.applySerial = root.requestSerial
    root.opened = false
    root.dmenuQuery = ""
    root.finishRequest(value)
    root.mode = "menu"
  }

  // Hand the answer back the way omarchy-menu-select/input expect it: the
  // value (if any) into selectionFile, then an empty doneFile as the signal
  // their poll loop waits on. A dismissed request writes only the signal, so
  // the caller sees an empty file and exits non-zero.
  function finishRequest(selection) {
    if (!root.requestActive || !root.doneFile) {
      root.opened = false
      return
    }

    var activeSelectionFile = root.selectionFile
    var activeDoneFile = root.doneFile
    root.requestActive = false
    root.selectionFile = ""
    root.doneFile = ""

    if (selection === null || selection === undefined) {
      resultProc.command = ["bash", "-c", ": > " + Util.shellQuote(activeDoneFile)]
    } else {
      resultProc.command = ["bash", "-c",
        "printf '%s\\n' " + Util.shellQuote(selection) + " > " + Util.shellQuote(activeSelectionFile)
        + "; : > " + Util.shellQuote(activeDoneFile)]
    }
    resultProc.running = true
  }

  function openDmenu(payload) {
    root.disarmLaunchExit()
    root.requestSerial += 1
    root.mode = payload.mode === "input" ? "input" : "select"
    root.dmenuPrompt = String(payload.prompt || (root.mode === "input"
      ? Commons.I18n.t("menu.inputPrompt", "Input")
      : Commons.I18n.t("menu.selectPrompt", "Select")))
    root.dmenuOptions = Array.isArray(payload.options) ? payload.options : []
    root.dmenuMultiple = root.mode === "select" && payload.multiple === true
    root.dmenuOnChange = root.dmenuMultiple && Array.isArray(payload.onChange)
      && payload.onChange.every(function(arg) { return typeof arg === "string" }) ? payload.onChange : []
    root.dmenuChangeKey = String(payload.changeKey || JSON.stringify(root.dmenuOnChange))
    root.dmenuSelected = WheelModel.dmenuSelections(root.dmenuOptions,
      Array.isArray(payload.selected) ? payload.selected : [], root.dmenuOnChange.length > 0)
    root.dmenuSaved = root.dmenuSelected
    if (root.dmenuOnChange.length > 0)
      root.dmenuSelected = WheelModel.dmenuSelections(root.dmenuOptions, selectionProc.requestedSelection(), true)
    root.selectionFile = String(payload.selectionFile || "")
    root.doneFile = String(payload.doneFile || "")
    root.requestActive = !!root.doneFile
    root.dmenuWidth = Math.max(1, Number(payload.width || 300))
    root.dmenuMaxHeight = Math.max(0, Number(payload.maxHeight || 0))
    root.dmenuQuery = ""
    root.dmenuIndex = 0
    root.activeMenu = "root"
    root.navStack = []
    root.opened = true
    root.rebuildDmenuRows()
    Qt.callLater(function() { dmenuFilterInput.forceActiveFocus() })
  }

  function keybindingsTitle() {
    var entry = root.item("learn.keybindings")
    return (entry && entry.label) ? entry.label : "Keybindings"
  }

  function refreshKeybindings() {
    if (keybindingsProc.running) {
      root.keybindingsRefreshPending = true
      return
    }
    root.keybindingsRefreshPending = false
    keybindingsProc.collected = ""
    keybindingsProc.command = ["omarchy-menu-keybindings", "--records"]
    keybindingsProc.running = true
  }

  function openKeybindings() {
    root.disarmLaunchExit()
    root.requestSerial += 1
    root.mode = "keybindings"
    root.dmenuPrompt = root.keybindingsTitle()
    root.dmenuOptions = root.keybindingsOptions
    root.dmenuMultiple = false
    root.dmenuOnChange = []
    root.dmenuChangeKey = ""
    root.dmenuSelected = []
    root.dmenuSaved = []
    root.selectionFile = ""
    root.doneFile = ""
    root.requestActive = false
    root.dmenuWidth = 800
    root.dmenuMaxHeight = 500
    root.dmenuQuery = ""
    root.dmenuIndex = 0
    root.activeMenu = "root"
    root.navStack = []
    root.opened = true
    root.rebuildDmenuRows()
    root.refreshKeybindings()
    Qt.callLater(function() { dmenuFilterInput.forceActiveFocus() })
  }

  function cancel() {
    if (root.dmenuActive) root.finishRequest(null)
    root.mode = "menu"
    root.opened = false
    root.dmenuQuery = ""
    root.dmenuRows = []
    root.dmenuIndex = 0
    root.dmenuSelected = []
    root.dmenuSaved = []
    root.dmenuOnChange = []
    root.dmenuOptions = []
    root.selectionFile = ""
    root.doneFile = ""
    root.requestActive = false
    exitAnim.stop()
    menuAnim.stop()
    root.menuT = 1
    pressTimer.stop()
    wheelHolder.scale = 1
    wheelHolder.opacity = 1
    root.shockT = 0
    root.pressedIndex = -1
    root.confirmOpen = false
    root.confirmTarget = null
    root.editorOpen = false
    root.editorPending = false
    root.pendingProviderRoute = ""
    root.editorFormOpen = false
    root.editorEditingId = ""
    root.editorError = ""
    root.pendingRoute = ""
    root.filterText = ""
    root.ringMatchMap = ({})
    root.bestGlobal = null
    root.matchCount = 0
    root.hoveredIndex = -1
    root.navStack = []
  }

  function setActiveMenu(id, pushHistory) {
    if (!root.item(id)) id = "root"
    if (pushHistory && id !== root.activeMenu) root.navStack = root.navStack.concat([root.activeMenu])
    root.activeMenu = id
    root.hoveredIndex = -1
    root.pressedIndex = -1
    root.filterText = ""
    root.rebuildWheel()
    root.invalidateVolatileProvider(id)
    root.loadProviderForMenu(id)
    root.wheelSerial++
    // Snap back so the morph is always visible (see openExistingMenu).
    root.menuT = 0
    menuAnim.restart()
  }

  function goBack() {
    if (root.navStack.length > 0) {
      var stack = root.navStack
      var previous = stack[stack.length - 1]
      root.navStack = stack.slice(0, -1)
      root.setActiveMenu(previous, false)
      return
    }
    var active = root.item(root.activeMenu)
    if (active && active.parent && active.parent !== "") {
      root.setActiveMenu(active.parent === "root" ? "root" : active.parent, false)
      return
    }
    root.cancel()
  }

  function triggerLaunch(entry) {
    if (!entry || root.launchFlashing) return
    root.launchLabel = root.labelFor(entry)
    root.launchFlashing = true
    exitAnim.restart()
  }

  // A summon that lands while the launch exit is mid-flight (the plugin
  // picker a Setup > Plugins wedge action summons back inside the 190ms
  // exit window) must not inherit the pending exit: without this, exitAnim's
  // onFinished fires cancel() on the fresh request and the picker closes the
  // instant it appears. stop() never emits finished, so no late cancel()
  // fires; restore the visuals the animation was mid-way through fading.
  function disarmLaunchExit() {
    if (!root.launchFlashing) return
    exitAnim.stop()
    root.launchFlashing = false
    wheelHolder.scale = 1
    wheelHolder.opacity = 1
  }

  function pressWedge(index) {
    if (index < 0 || index >= root.currentRows.length) return
    root.pressedIndex = index
    glowRing.requestPaint()
    pressTimer.restart()
  }

  Timer {
    id: pressTimer
    interval: 140
    repeat: false
    onTriggered: {
      root.pressedIndex = -1
      glowRing.requestPaint()
    }
  }

  function activateEntry(entry) {
    if (!entry || root.launchFlashing) return
    if (root.isDisabled(entry)) return
    if (entry.kind === "menu" || entry.kind === "link") {
      var target = entry.kind === "link" ? entry.target : entry.id
      root.setActiveMenu(target || entry.id, true)
    } else if (entry.kind === "app") {
      var appId = entry.appId
      var label = entry.label
      root.triggerLaunch(entry)
      root.launchApp(appId, label)
    } else {
      var msg = root.destructiveMessage(entry)
      if (msg) {
        root.confirmTarget = entry
        confirmDialog.selectedIndex = 0
        root.confirmOpen = true
        return
      }
      root.triggerLaunch(entry)
      root.recordEntryLaunch(entry)
      root.runAction(entry.action)
    }
  }

  // Power actions that must never fire on a misclick. Matched on the
  // command's first token so trailing args can't sneak past.
  function destructiveMessage(entry) {
    if (!entry || entry.kind !== "action") return ""
    var cmd = String(entry.action || "").split(/\s+/)[0]
    if (cmd === "omarchy-system-shutdown") return "Shut down now?"
    if (cmd === "omarchy-system-reboot") return "Reboot now?"
    if (cmd === "omarchy-system-logout") return "Log out now?"
    return ""
  }

  function cancelConfirm() {
    root.confirmOpen = false
    root.confirmTarget = null
    confirmDialog.selectedIndex = 0
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function confirmDestructive() {
    var target = root.confirmTarget
    root.confirmOpen = false
    root.confirmTarget = null
    if (!target || !target.action) return
    root.recordEntryLaunch(target)
    root.cancel()
    root.runAction(target.action)
  }

  function activateIndex(index) {
    if (index < 0 || index >= root.currentRows.length) return
    var entry = root.currentRows[index]
    // Flash launches (menus navigate away instantly, clearing the press).
    if (entry && entry.kind !== "menu" && entry.kind !== "link") root.pressWedge(index)
    root.activateEntry(entry)
  }

  function runAction(action) {
    var command = String(action || "")
    if (!command) return
    Util.execDetached(command)
  }

  // ---- rows for the current ring ----
  function isVisible(entry) {
    return WheelModel.isVisible(root.items, root.itemOrder, root.whenResults, entry)
  }
  function labelFor(entry) {
    return WheelModel.labelFor(entry, root.checkedResults, root.disabledResults)
  }
  // A `disabled:` row is software the machine already has: it stays on the
  // ring so the list it belongs to reads whole, but it cannot be picked.
  function isDisabled(entry) {
    return WheelModel.isDisabled(root.disabledResults, entry)
  }

  function rebuildWheel() {
    var rows = []
    if (root.rowsLoaded) {
      for (var i = 0; i < root.itemOrder.length; i++) {
        var child = root.item(root.itemOrder[i])
        if (!child || child.parent !== root.activeMenu) continue
        if (!root.isVisible(child)) continue
        rows.push(child)
      }
      if (root.activeMenu === "apps" || WheelModel.isDescendantOf(root.items, root.activeMenu, "apps")) {
        rows.sort(function(a, b) {
          var al = String(a.label || "").toLowerCase()
          var bl = String(b.label || "").toLowerCase()
          if (al < bl) return -1
          if (al > bl) return 1
          return String(a.id) < String(b.id) ? -1 : 1
        })
      }
    }
    root.currentRows = rows
    if (root.hoveredIndex >= rows.length) root.hoveredIndex = -1
    root.rebuildSearch()
  }

  function matchesQuery(entry, query) {
    return WheelModel.matchesQuery(entry, query, root.isVisible(entry))
  }
  function searchScore(entry, query) {
    return WheelModel.searchScore(root.items, entry, query)
  }
  function isRingMatch(entry) {
    if (!root.filterText.trim() || !entry) return true
    return root.ringMatchMap[entry.id] === true
  }

  function setFilter(next) {
    root.filterText = String(next || "")
    root.rebuildSearch()
  }

  // Recompute filter matches: ring-local map for dimming + global best
  // (deep under the active ring) for the hub readout and Enter-to-launch.
  // Hover snaps to the best ring match; -1 when the ring has none.
  function rebuildSearch() {
    var q = root.filterText.trim()
    var map = ({})
    var best = null
    var bestRingScore = 0
    var bestRingIndex = -1
    var count = 0
    if (q) {
      var scored = []
      for (var i = 0; i < root.itemOrder.length; i++) {
        var entry = root.item(root.itemOrder[i])
        if (!entry || entry.id === "root") continue
        if (!WheelModel.isDescendantOf(root.items, entry.id, root.activeMenu)) continue
        if (!root.matchesQuery(entry, q)) continue
        var s = root.searchScore(entry, q)
        scored.push({ entry: entry, score: s })
        if (entry.parent === root.activeMenu) {
          map[entry.id] = true
          if (bestRingIndex < 0 || s < bestRingScore) {
            bestRingScore = s
            bestRingIndex = root.ringIndexOf(entry.id)
          }
        }
      }
      scored.sort(function(a, b) {
        if (a.score !== b.score) return a.score - b.score
        var ap = WheelModel.pathFor(root.items, a.entry.id)
        var bp = WheelModel.pathFor(root.items, b.entry.id)
        return ap < bp ? -1 : (ap > bp ? 1 : 0)
      })
      count = scored.length
      best = scored.length > 0 ? scored[0].entry : null
    }
    root.ringMatchMap = map
    root.bestGlobal = best
    root.matchCount = count
    root.hoveredIndex = q ? bestRingIndex : (root.hoveredIndex >= root.currentRows.length ? -1 : root.hoveredIndex)
    root.wheelSerial++
  }

  function ringIndexOf(id) {
    for (var i = 0; i < root.currentRows.length; i++)
      if (root.currentRows[i] && root.currentRows[i].id === id) return i
    return -1
  }

  // Arrow-step hover; while filtering, cycle matching wedges only.
  function stepHover(delta) {
    var n = root.currentRows.length
    if (n === 0) return
    if (!root.filterText.trim()) {
      root.hoveredIndex = root.hoveredIndex < 0
        ? (delta < 0 ? n - 1 : 0)
        : (root.hoveredIndex + delta + n) % n
      return
    }
    var idxs = []
    for (var i = 0; i < n; i++) {
      var entry = root.currentRows[i]
      if (entry && root.ringMatchMap[entry.id] === true) idxs.push(i)
    }
    if (idxs.length === 0) { root.hoveredIndex = -1; return }
    var pos = idxs.indexOf(root.hoveredIndex)
    if (pos < 0) pos = delta < 0 ? idxs.length - 1 : 0
    else pos = (pos + delta + idxs.length) % idxs.length
    root.hoveredIndex = idxs[pos]
  }

  function activeTitle() {
    var entry = root.item(root.activeMenu)
    if (!entry || root.activeMenu === "root") return "Go"
    return entry.title || entry.label
  }
  function activePath() {
    if (root.activeMenu === "root") return ""
    return WheelModel.pathFor(root.items, root.activeMenu)
  }

  // Hub readout: wedges carry icons only, the focused wedge's text lives
  // in the center circle (classic weapon-wheel behavior).
  function hoveredEntry() {
    if (root.hoveredIndex < 0 || root.hoveredIndex >= root.currentRows.length) return null
    return root.currentRows[root.hoveredIndex]
  }
  // The entry the hub readout follows: deep best match while filtering,
  // hovered wedge otherwise. Null when the hub shows only the menu itself.
  function hubEntry() {
    if (root.filterText.trim()) return root.bestGlobal
    return root.hoveredEntry()
  }
  function hubEntryIsImage() {
    var e = root.hubEntry()
    return !!e && (e.kind === "app" || root.isImageIcon(e.icon))
  }
  function hubEntryIconSource() {
    var e = root.hubEntry()
    if (!e) return ""
    if (e.kind === "app") return root.iconSourceFor(e.appIcon)
    return root.iconSourceFor(e.icon)
  }
  function hubTitle() {
    if (root.launchFlashing) return root.launchLabel
    if (root.filterText.trim()) {
      if (root.bestGlobal) return root.labelFor(root.bestGlobal)
      return "No matches"
    }
    var e = root.hoveredEntry()
    return e ? root.labelFor(e) : root.activeTitle()
  }
  function hubSub() {
    if (root.launchFlashing) return "launching…"
    if (root.filterText.trim()) {
      if (root.bestGlobal) return WheelModel.pathFor(root.items, root.bestGlobal.id)
      return "for “" + root.filterText.trim() + "”"
    }
    var e = root.hoveredEntry()
    if (!e) return root.activeMenu === "root" ? root.currentRows.length + " items" : "hub: back"
    if (e.kind === "menu" || e.kind === "link") {
      var target = e.kind === "link" ? e.target : e.id
      // Provider-backed submenus (Apps, fonts) have no countable children
      // until their enumeration lands — never claim "0 items" meanwhile.
      if (e.provider && !(root.providersLoaded && root.providersLoaded[target])) return "…"
      var n = WheelModel.childCount(root.items, root.itemOrder, target)
      return n + (n === 1 ? " item ›" : " items ›")
    }
    if (e.kind === "app") return e.description || "launch app"
    return e.description || "run command"
  }

  // ---- wedge geometry: N dynamic sectors, first centered on top ----
  function stepDeg() {
    return root.currentRows.length > 0 ? 360 / root.currentRows.length : 360
  }
  function centerDeg(index) {
    return -90 + index * root.stepDeg()
  }
  function wedgeIndexAt(x, y, cx, cy) {
    var n = root.currentRows.length
    if (n === 0) return -1
    var dx = x - cx
    var dy = y - cy
    var r = Math.sqrt(dx * dx + dy * dy)
    if (r < root.hubRadius + root.wedgeGap || r > root.wheelRadius + Style.space(40)) return -1
    var deg = Math.atan2(dy, dx) * 180 / Math.PI
    var step = 360 / n
    var rel = ((deg + 90 + step / 2) % 360 + 360) % 360
    return Math.floor(rel / step) % n
  }

  // ---- JSONC sources ----
  function parseMenuJsonc(raw) { return WheelModel.parseMenuJsonc(raw) }

  function rebuildItemsFromSources() {
    // Both JSONC sources report independently (and in either order). A
    // merge with only one side would miss ids (e.g. "apps" lives in the
    // defaults) and mis-resolve a stashed pendingRoute to root.
    if (!root.defaultReported || !root.userReported) return
    var dids = ({})
    for (var d = 0; d < root.defaultMenuItems.length; d++) dids[root.defaultMenuItems[d].id] = true
    root.defaultIds = dids
    // Island rewrites the shared user file so stock entries (apps, system,
    // theme, ...) launch the island instead. Ignore those overrides here so
    // the Apps wedge keeps drilling into provider categories; the file is
    // untouched so the stock menu keeps island's behavior.
    var cleanUser = WheelModel.scrubIslandHijacks(root.defaultMenuItems, root.userMenuItems)
    if (cleanUser.length !== root.userMenuItems.length)
      root.traceEvent("scrubbed " + (root.userMenuItems.length - cleanUser.length) + " island hijack(s)")
    var merged = WheelModel.mergeMenuSources(root.defaultMenuItems, cleanUser)
    root.providerRevision += 1
    root.providersLoaded = ({})
    root.providerQueue = []
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    root.rowsLoaded = true
    root.ensureRecentMenu()
    root.rebuildRecentRows()
    root.evaluateGuards()
    root.traceEvent("rebuild pending=" + root.pendingRoute + " opened=" + root.opened + " active=" + root.activeMenu)
    if (root.editorPending) {
      root.editorPending = false
      root.openEditor()
      return
    }
    if (root.pendingRoute) {
      var route = root.pendingRoute
      root.pendingRoute = ""
      root.openRoute(route)
      return
    }
    if (root.opened) {
      root.rebuildWheel()
      root.loadProviderForMenu(root.activeMenu)
      root.wheelSerial++
    } else {
      root.rebuildWheel()
    }
  }

  // ---- providers (same contract as omarchy.menu) ----
  // The scoped shell.appLibrary facade is null on this host (verified via
  // debugApps: null both for kept startup-loaded and fresh summoned
  // instances), so "apps" falls back to a self-sufficient .desktop scan
  // (appscan.py) with client-side icon resolution. When the facade exists
  // the native path is preferred (hidden-entry filtering, launch feedback).
  function appsScannerPath() {
    try {
      return decodeURIComponent(String(Qt.resolvedUrl("appscan.py")).replace(/^file:\/\//, ""))
    } catch (e) { return "" }
  }

  readonly property var providers: ({
    "apps": {
      script: "",
      volatile: true
    },
    "fonts": {
      script: "current=$(omarchy-font-current 2>/dev/null); omarchy-font-list 2>/dev/null | while read -r f; do [[ -z $f ]] && continue; printf '%s\\t%s\\t%s\\n' \"$f\" \"$f\" \"$current\"; done",
      icon: "\ue699",
      volatile: true,
      actionFor: function(value) { return "omarchy-font-set " + Util.shellQuote(value) }
    },
    "power-profiles": {
      script: "current=$(powerprofilesctl get 2>/dev/null); omarchy-powerprofiles-list 2>/dev/null | while read -r p; do [[ -z $p ]] && continue; printf '%s\\t%s\\t%s\\n' \"$p\" \"$p\" \"$current\"; done",
      icon: "\udb81\udc0b",
      // Profile names are powerprofilesctl ids; only the label is translated,
      // and the id stays searchable through the row value.
      labelFor: function(value) {
        if (value === "power-saver") return Commons.I18n.t("menu.powerProfilePowerSaver")
        if (value === "balanced") return Commons.I18n.t("menu.powerProfileBalanced")
        if (value === "performance") return Commons.I18n.t("menu.powerProfilePerformance")
        return value
      },
      actionFor: function(value) { return "omarchy-powerprofiles-set autodetect " + Util.shellQuote(value) }
    },
    // Installed kernels. The names are package names, identical in every
    // language, so no label translation: the checkmark marks the running one.
    "kernels": {
      script: "current=$(omarchy-kernel get 2>/dev/null); omarchy-kernel list 2>/dev/null | while read -r k; do [[ -z $k ]] && continue; printf '%s\\t%s\\t%s\\n' \"$k\" \"$k\" \"$current\"; done",
      icon: "\uf17c",
      volatile: true,
      actionFor: function(value) { return "omarchy-kernel set " + Util.shellQuote(value) }
    },
    // systemd-boot's snapshot entries, newest first, as omarchy-boot-sync
    // published them. Picking one boots it once; it can be restored from there.
    // On Limine, omarchy-snapshot list asks sudo for snapper's table, which a
    // menu has no terminal for.
    "snapshots": {
      script: "[[ $(omarchy-boot-backend) == systemd-boot ]] || exit 0; omarchy-snapshot list 2>/dev/null | while IFS=$'\\t' read -r n title; do [[ -z $n ]] && continue; printf '%s\\t%s\\t\\n' \"$title\" \"$n\"; done",
      icon: "\udb80\udc6f",
      volatile: true,
      actionFor: function(value) { return "omarchy-launch-floating-terminal-with-presentation omarchy-snapshot boot " + Util.shellQuote(value) }
    },
    // Rows carry a fourth field (the English name) so searching "danish"
    // finds the row labeled with its native name.
    "languages": {
      script: "current=$(omarchy-language 2>/dev/null); omarchy-language list 2>/dev/null | while IFS=$'\\t' read -r name code english; do [[ -z $code ]] && continue; printf '%s\\t%s\\t%s\\t%s\\n' \"$name\" \"$code\" \"$current\" \"$english\"; done",
      icon: "\uf1ab",
      volatile: true,
      actionFor: function(value) { return "omarchy-language " + Util.shellQuote(value) }
    }
  })

  function slugify(value) { return WheelModel.slugify(value) }

  // Apps are grouped into XDG-category sub-wheels so the Apps ring holds
  // ~10 wedges instead of one per installed app. Order doubles as
  // priority: an app matching several mains lands in the first listed.
  readonly property var appCategories: [
    { key: "Game",        label: "Games",       icon: "\uf11b" },
    { key: "Network",     label: "Internet",    icon: "\uf0ac" },
    { key: "AudioVideo",  label: "Media",       icon: "\uf001" },
    { key: "Graphics",    label: "Graphics",    icon: "\uf03e" },
    { key: "Office",      label: "Office",      icon: "\uf15c" },
    { key: "Development", label: "Development", icon: "\uf121" },
    { key: "Education",   label: "Education",   icon: "\uf19d" },
    { key: "Science",     label: "Science",     icon: "\uf0c3" },
    { key: "System",      label: "System",      icon: "\uf0ad" },
    { key: "Settings",    label: "Settings",    icon: "\uf013" },
    { key: "Utility",     label: "Utilities",   icon: "\uf1de" },
    { key: "Other",       label: "Other",       icon: "\uf1b2" }
  ]
  // Top-level Recent menu icon (matches the old apps.recent wedge).
  readonly property string recentMenuIcon: "\uf1da"

  // Apps are bucketed into their XDG main category only. The global
  // top-level Recent menu duplicates rows separately (see rebuildRecentRows),
  // so nothing here diverts into Recent.
  function appCategoryFor(appId, cats) {
    var list = Array.isArray(cats) ? cats : String(cats || "").split(/[;,\s]+/)
    for (var i = 0; i < root.appCategories.length - 1; i++) {
      var key = root.appCategories[i].key
      for (var j = 0; j < list.length; j++)
        if (list[j] === key) return root.appCategories[i]
    }
    return root.appCategories[root.appCategories.length - 1]
  }

  // ---- hidden desktop entries (stock parity) ----
  // The stock menu hides apps from two lists; ids in either never get rows
  // here (categories, Recent duplicates, or search). Verbatim port of the
  // stock AppLibrary hide loading, ids normalized the same way.
  property var configuredHiddenEntryIds: ({})
  property var desktopHiddenEntryIds: ({})
  property bool hiddenEntriesScanned: false

  function normalizeDesktopId(id) {
    var value = String(id || "").trim()
    if (value.slice(-8) === ".desktop") value = value.slice(0, -8)
    return value
  }

  function isHiddenApp(appId) {
    var id = root.normalizeDesktopId(appId)
    if (!id) return false
    return root.configuredHiddenEntryIds[id] === true || root.desktopHiddenEntryIds[id] === true
  }

  function loadConfiguredHides(rawText) {
    var next = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var id = root.normalizeDesktopId(lines[i])
      if (id.length > 0) next[id] = true
    }
    root.configuredHiddenEntryIds = next
    root.refreshAppsForHides()
  }

  function loadDesktopHiddenEntries(rawText) {
    var next = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var id = root.normalizeDesktopId(lines[i])
      if (id.length > 0) next[id] = true
    }
    root.desktopHiddenEntryIds = next
    root.refreshAppsForHides()
  }

  function hiddenEntryScanCommand() {
    var desktop = [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"), Quickshell.env("DESKTOP_SESSION")].filter(function(v) { return String(v || "").length > 0 }).join(":")
    var script = root.omarchyPath + "/shell/services/hidden-entries.sh"
    return Util.shellQuote(script) + " " + Util.shellQuote(desktop)
  }

  // The shell facade already filters hidden entries (AppLibrary.isHiddenEntry),
  // so the private DE scan only exists for the fallback path. Run it once per
  // shell lifetime there: hidden entries change rarely, and the configured
  // hide file is watched separately.
  function refreshHiddenEntries() {
    if (root.appLibrary) return
    if (!root.hiddenEntriesScanned && !hiddenEntryScan.running) hiddenEntryScan.running = true
  }

  // Re-enumerate Apps once hide lists land after it; a no-op before the
  // first enumeration, when Apps was never opened, or mid-scan.
  function refreshAppsForHides() {
    if (!root.rowsLoaded || !root.providersLoaded["apps"]) return
    if (providerProc.running) return
    root.providersLoaded["apps"] = false
    root.startProviderForMenu("apps")
  }

  // Shared organizer: flat app infos -> category submenus + app rows.
  // infos: [{appId, label, description, icon, aliases, cats}]
  // Also refreshes the appInfoById cache the global Recent menu resolves
  // app duplicates from.
  function organizeAppRows(infos, menuId) {
    root.cacheAppInfos(infos)
    var sorted = (infos || []).slice().sort(function(a, b) {
      var al = String(a.label || "").toLowerCase()
      var bl = String(b.label || "").toLowerCase()
      if (al < bl) return -1
      if (al > bl) return 1
      return String(a.appId) < String(b.appId) ? -1 : 1
    })
    var buckets = ({})
    for (var i = 0; i < sorted.length; i++) {
      var info = sorted[i]
      var cat = root.appCategoryFor(info.appId, info.cats).key
      if (!buckets[cat]) buckets[cat] = []
      buckets[cat].push(info)
    }
    var rows = []
    var takenIds = ({})
    for (var c = 0; c < root.appCategories.length; c++) {
      var meta = root.appCategories[c]
      var apps = buckets[meta.key]
      if (!apps || apps.length === 0) continue
      var subId = menuId + "." + meta.key.toLowerCase()
      rows.push({
        id: subId, parent: menuId, kind: "menu",
        icon: meta.icon, iconFont: Style.fontFamily, appIcon: "", appId: "",
        label: meta.label, title: "",
        target: "", description: "", action: "",
        provider: "", aliases: [], when: "", checked: "", order: 0,
        generated: true
      })
      for (var k = 0; k < apps.length; k++) {
        var info = apps[k]
        var rowId = subId + "." + info.appId
        while (takenIds[rowId]) rowId += "-"
        takenIds[rowId] = true
        rows.push({
          id: rowId, parent: subId, kind: "app",
          icon: "", appIcon: info.icon, appId: info.appId,
          label: info.label, title: "",
          target: "", description: info.description, action: "",
          provider: "", aliases: info.aliases, when: "", checked: "", order: 0,
          generated: true
        })
      }
    }
    return rows
  }

  function mergeAppRows() {
    if (!root.appLibrary) return
    var rows = root.appLibrary.sortedEntries("")
    var infos = []
    for (var j = 0; j < rows.length; j++) {
      var entry = rows[j].entry
      var appId = String(entry.id || "")
      if (!appId) continue
      if (root.isHiddenApp(appId)) continue
      var subtext = root.appLibrary.entrySubtext(entry)
      var aliases = subtext ? [subtext] : []
      try {
        if (entry.keywords && typeof entry.keywords.join === "function") aliases = aliases.concat(entry.keywords)
      } catch (e) {}
      var cats = []
      try {
        // DesktopEntry.categories is a QStringList. QML exposes it as an
        // array-like value, not always as a JS Array, so test the shape
        // rather than Array.isArray alone or every app falls into "Other".
        var rawCats = entry.categories
        if (typeof rawCats === "string") cats = rawCats.split(/[;,\s]+/)
        else if (rawCats && typeof rawCats.length === "number") {
          for (var ci = 0; ci < rawCats.length; ci++) if (rawCats[ci]) cats.push(String(rawCats[ci]))
        }
      } catch (e2) {}
      infos.push({
        appId: appId, label: root.appLibrary.entryName(entry),
        description: subtext, icon: String(entry.icon || ""),
        aliases: aliases, cats: cats
      })
    }
    var merged = WheelModel.swapProviderRows(root.items, root.itemOrder, "apps", root.organizeAppRows(infos, "apps"))
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    root.refreshIconIndex()
    root.refreshHiddenEntries()
    root.rebuildRecentRows()
  }

  // Native enumeration via Quickshell DesktopEntries (no subprocess, no
  // shell facade needed). Looted idea from signaldirective/radial-menu
  // (WTFPL): they read DesktopEntries.applications.values directly instead
  // of shelling out. We keep our own grouping/search model — only the
  // enumeration source is shared. Returns true when it produced rows.
  function mergeDesktopEntries(menuId) {
    var values = null
    try {
      values = DesktopEntries.applications.values
    } catch (e) { return false }
    if (!values || !values.length) return false
    var infos = []
    var seenIds = ({})
    for (var i = 0; i < values.length; i++) {
      var en = values[i]
      if (!en) continue
      var appId = String((en.id || "").replace(/\.desktop$/, ""))
      var label = String(en.name || "")
      if (!appId || !label || seenIds[appId]) continue
      if (root.isHiddenApp(appId)) continue
      seenIds[appId] = true
      var generic = String(en.genericName || "")
      var comment = String(en.comment || "")
      var aliases = []
      try {
        var kw = en.keywords
        for (var k = 0; kw && k < kw.length; k++) if (kw[k]) aliases.push(String(kw[k]))
      } catch (e2) {}
      if (generic) aliases.push(generic)
      if (comment && comment !== generic) aliases.push(comment)
      var cats = []
      try {
        var c = en.categories
        if (c && typeof c.length === "number") {
          for (var j = 0; j < c.length; j++) if (c[j]) cats.push(String(c[j]))
        }
      } catch (e3) {}
      infos.push({
        appId: appId, label: label, description: generic || comment,
        icon: String(en.icon || ""), aliases: aliases, cats: cats
      })
    }
    if (infos.length === 0) return false
    var merged = WheelModel.swapProviderRows(root.items, root.itemOrder, menuId, root.organizeAppRows(infos, menuId))
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    root.refreshIconIndex()
    root.refreshHiddenEntries()
    root.rebuildRecentRows()
    return true
  }

  function startProviderForMenu(id) {
    var entry = root.item(id)
    if (!entry || !entry.provider || root.providersLoaded[id]) return
    if (entry.provider === "apps" && root.appLibrary) {
      root.providersLoaded[id] = true
      root.mergeAppRows()
      return
    }
    if (entry.provider === "apps") {
      // Fast path first: synchronous, no python/bash spawn. Falls through
      // to appscan.py only when DesktopEntries is empty/unavailable.
      root.providersLoaded[id] = true
      try {
        if (root.mergeDesktopEntries(id)) return
      } catch (e) {}
      root.providersLoaded[id] = false
    }
    var spec = root.providers[entry.provider]
    if (!spec) return
    var script = spec.script
    if (entry.provider === "apps") {
      var scanner = root.appsScannerPath()
      if (!scanner) return
      script = "python3 " + Util.shellQuote(scanner)
    }
    if (!script) return
    root.providersLoaded[id] = true
    providerProc.menuId = id
    providerProc.providerKey = entry.provider
    providerProc.revision = root.providerRevision
    providerProc.collected = ""
    providerProc.command = ["bash", "-lc", script]
    providerProc.running = true
  }

  // Bash fallback rows for the apps provider: `<id>\t<Name>\t<Generic>\t<Icon>\t<Keywords>\t<Categories>`.
  function mergeAppsBash(collected, menuId) {
    var lines = String(collected || "").split("\n")
    var infos = []
    var seenIds = ({})
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line) continue
      var parts = line.split("\t")
      var appId = parts[0] || ""
      var label = parts[1] || ""
      if (!appId || !label || seenIds[appId]) continue
      if (root.isHiddenApp(appId)) continue
      seenIds[appId] = true
      var generic = parts[2] || ""
      var keywords = parts[4] || ""
      var aliases = []
      if (generic) aliases.push(generic)
      var kw = keywords.split(/[;\s]+/)
      for (var k = 0; k < kw.length; k++) if (kw[k]) aliases.push(kw[k])
      infos.push({
        appId: appId, label: label, description: generic,
        icon: parts[3] || "", aliases: aliases,
        cats: String(parts[5] || "").split(/[;,\s]+/)
      })
    }
    var merged = WheelModel.swapProviderRows(root.items, root.itemOrder, menuId, root.organizeAppRows(infos, menuId))
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    root.refreshIconIndex()
    root.refreshHiddenEntries()
    root.rebuildRecentRows()
  }

  readonly property string homeDir: Quickshell.env("HOME")

  // Display-time icon fallback: a partial user override (e.g. an
  // aliases-only entry) normalizes to icon:"" and would wipe the stock
  // glyph at merge. The merge itself stays a verbatim port of omarchy.menu
  // semantics — only the wheel's glyph lookup falls back to the stock icon
  // so a wedge never collapses to the "•" dot. Labels, visibility, and
  // search behavior are untouched.
  function defaultIconFor(id) {
    for (var i = 0; i < root.defaultMenuItems.length; i++) {
      var e = root.defaultMenuItems[i]
      if (e && e.id === id) return e.icon || ""
    }
    return ""
  }
  function glyphFor(entry) {
    if (!entry) return "•"
    if (entry.icon) return entry.icon
    return root.defaultIconFor(entry.id) || "•"
  }
  // Font twin of the icon fallback above: a stock glyph must render in the
  // stock font, not the override's (possibly empty) one — otherwise a
  // partial user override shows tofu instead of the stock mark.
  function defaultFontFor(id) {
    for (var i = 0; i < root.defaultMenuItems.length; i++) {
      var e = root.defaultMenuItems[i]
      if (e && e.id === id) return e.iconFont || ""
    }
    return ""
  }
  function glyphFontFor(entry) {
    if (!entry) return ""
    if (entry.icon) return entry.iconFont || ""
    return root.defaultFontFor(entry.id)
  }
  // Ink-normalized glyph size: every wedge/hub glyph inks the same box as
  // the image icons (see WheelModel.glyphPixelSize), so outline marks stop
  // sprawling past full-bleed tiles.
  function glyphPixelSizeFor(entry, box) {
    return WheelModel.glyphPixelSize(root.glyphFor(entry), root.glyphFontFor(entry), box)
  }

  // Custom image icons: any icon that looks like a path (absolute, ~,
  // file://, image://) renders as an image instead of a glyph. Works for
  // menu entries from omarchy-menu.jsonc as well as app icons.
  function isImageIcon(icon) {
    var value = String(icon || "")
    return value.charAt(0) === "/" || value.charAt(0) === "~"
      || value.indexOf("file://") === 0 || value.indexOf("image://") === 0
  }

  // Icon resolution with facade-first, index, then Quickshell-themed
  // fallback. The index is a verbatim port of the stock AppLibrary service:
  // Qt's themed lookup caches at process start and misses icons installed
  // later, so bare names resolve against a bash-scanned name -> file map
  // first (index hits also win over themed lookup, which can resolve an app
  // name to a wrong-context icon instead).
  property var iconIndex: ({})
  property var pendingIconIndex: ({})
  property var pendingIconScore: ({})
  property bool iconIndexScanned: false
  property bool iconIndexGraceElapsed: false

  function iconIndexScanCommand() {
    // List app/device icons across the XDG icon dirs and /usr/share/pixmaps
    // as "<path>" lines. SVGs are emitted before PNGs, but the parser
    // (indexIconLine) scores every hit — large PNGs, theme precedence —
    // rather than keeping the first, so emission order carries no weight.
    return [
      'dirs="$HOME/.icons $HOME/.local/share/icons";',
      'IFS=":"; for d in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do dirs="$dirs $d/icons"; done; unset IFS;',
      'for ext in svg png; do',
      '  for base in $dirs; do',
      '    [[ -d $base ]] && find "$base" \\( -path "*/apps/*" -o -path "*/devices/*" \\) -name "*.$ext" 2>/dev/null;',
      '  done;',
      '  find /usr/share/pixmaps -maxdepth 1 -name "*.$ext" 2>/dev/null;',
      'done'
    ].join(' ')
  }

  function iconSizeOf(path) {
    var m = /\/(\d+)x(\d+)\//.exec(String(path || ""))
    if (!m) return 0
    return Math.max(parseInt(m[1], 10) || 0, parseInt(m[2], 10) || 0)
  }

  function iconThemeOf(path) {
    var m = /\/icons\/([^/]+)\//.exec(String(path || ""))
    return m ? m[1] : ""
  }

  function indexIconLine(path) {
    var value = String(path || "").trim()
    if (value.length === 0) return
    var slash = value.lastIndexOf("/")
    var file = slash >= 0 ? value.slice(slash + 1) : value
    var dot = file.lastIndexOf(".")
    var name = dot > 0 ? file.slice(0, dot) : file
    if (name.length === 0) return
    var isSvg = /\.svg$/i.test(file)
    var size = root.iconSizeOf(value)
    // Prefer author-rendered rasters when big enough (>=256px): QtSvg
    // mangles some detailed SVGs into blobs (PdfCraft's lion loses all
    // dark detail and its clip-path), while the shipped 512px PNG is
    // correct. Otherwise scalable wins, then the largest small raster.
    // hicolor sorts last so a real theme's artwork keeps precedence.
    var score = (root.iconThemeOf(value) === "hicolor" ? 0 : 1000000000)
      + (!isSvg && size >= 256 ? 20000000 + size : (isSvg ? 10000000 : size))
    var prev = root.pendingIconScore[name]
    if (prev === undefined || score > prev) {
      root.pendingIconIndex[name] = value
      root.pendingIconScore[name] = score
    }
  }

  // Bare icon names: the private name→file index is a fallback for hosts
  // whose shell facade cannot resolve icons, not a startup chore. The host
  // injects `shell` just after the item is created, but `shell.appLibrary`
  // populates a moment later (verified live), so give the facade a short
  // grace before deciding it is unavailable.
  function refreshIconIndex() {
    if (root.appLibrary) return
    if (!root.shell || !root.iconIndexGraceElapsed) return
    if (!root.iconIndexScanned && !iconIndexScan.running) iconIndexScan.running = true
  }

  // An exact index miss also tries the `-bin` suffixed name:
  // repackaged binaries often ship `foo-bin.png` while the desktop file
  // declares `Icon=foo` (freedownloadmanager).
  // SVGs must rasterize large: QtSvg drops hairline detail (and honors
  // less of the spec — e.g. clipPath) when rastered at display size, so a
  // detailed mark like PdfCraft's lion arrives as a blank blob. A 512px
  // raster downscaled by the scene keeps the detail (verified against a
  // reference 55px raster, which preserves it). PNGs keep display-size
  // raster (their bytes are already final; upscaling would only blur).
  function svgSource(url) {
    var value = String(url || "").toLowerCase()
    return value.indexOf("file://") === 0 && value.indexOf(".svg") === value.length - 4
  }
  function iconSourceFor(icon) {
    var value = String(icon || "")
    if (root.appLibrary) return root.appLibrary.iconSource(value)
    if (!value) return Quickshell.iconPath("application-x-executable", true)
    if (value.indexOf("file://") === 0 || value.indexOf("image://") === 0) return value
    if (value.charAt(0) === "~") return Util.fileUrl(root.homeDir + value.slice(1))
    if (value.charAt(0) === "/") return Util.fileUrl(value)
    var indexed = root.iconIndex[value] || root.iconIndex[value + "-bin"]
    if (indexed) return Util.fileUrl(indexed)
    var themed = Quickshell.iconPath(value, true)
    if (themed && themed.length > 0) return themed
    return Quickshell.iconPath("application-x-executable", true)
  }

  // ---- global Recent (persisted in ~/.local/state/omarchy/omawheel-recents.json) ----
  // A top-level "Recent" wedge duplicating the latest launches of any kind:
  // apps (by desktop id) and menu actions (by item id). Duplicates only -
  // originals keep their normal spots. Files written by older versions
  // (a bare array of app ids) migrate to app entries on load.
  readonly property int recentMax: 8
  property string recentsPath: Quickshell.env("HOME") + "/.local/state/omarchy/omawheel-recents.json"
  property var recentEntries: []
  // Last full app infos by desktop id, refreshed by organizeAppRows on every
  // apps enumeration. Recent app duplicates resolve through this cache.
  property var appInfoById: ({})

  FileView {
    id: recentsFile
    path: root.recentsPath
    watchChanges: false
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        root.recentEntries = root.normalizeRecents(parsed)
      } catch (e) { root.recentEntries = [] }
      if (root.rowsLoaded) { root.ensureRecentMenu(); root.rebuildRecentRows() }
      // Older releases left this file at 0644. Lock it down the moment we
      // see it, not only on the next launch that rewrites it.
      root.protectRecentsFile()
    }
    onLoadFailed: { root.recentEntries = [] }
  }

  function normalizeRecents(parsed) {
    var out = []
    if (!Array.isArray(parsed)) return out
    for (var i = 0; i < parsed.length && out.length < root.recentMax; i++) {
      var e = parsed[i]
      if (typeof e === "string") {
        if (e) out.push({ k: "app", id: e })
      } else if (e && typeof e === "object") {
        var k = e.k === "action" ? "action" : "app"
        var id = String(e.id || "")
        if (id) out.push({ k: k, id: id })
      }
    }
    return out
  }

  function cacheAppInfos(infos) {
    var next = ({})
    var list = infos || []
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].appId) next[list[i].appId] = list[i]
    }
    root.appInfoById = next
  }

  // Recents are written by a helper process rather than from QML: the JSON
  // payload travels over stdin, so it never shows up in a command line
  // (argv is readable by other local accounts through /proc), and the file
  // is only ever created as 0600 — via a private temp file plus rename, so
  // it is never briefly world-readable while its contents are written.
  readonly property string recentsScript: [
    "import os, sys, tempfile",
    "path = " + JSON.stringify(root.recentsPath),
    "directory = os.path.dirname(path)",
    "os.makedirs(directory, mode=0o700, exist_ok=True)",
    "if os.path.exists(path): os.chmod(path, 0o600)",
    "data = sys.stdin.readline().strip()",
    "if not data: sys.exit(0)",
    "handle, temp = tempfile.mkstemp(dir=directory, prefix=\".omawheel-recents.\")",
    "try:",
    "    with os.fdopen(handle, \"w\", encoding=\"utf-8\") as stream:",
    "        stream.write(data)",
    "    os.replace(temp, path)",
    "except BaseException:",
    "    try: os.unlink(temp)",
    "    except OSError: pass",
    "    raise"
  ].join("\n")

  Process {
    id: recentsWriter
    stdinEnabled: true
    command: ["python3", "-c", root.recentsScript]
    // Payload handed over on the next run, one at a time. Still "" when the
    // helper starts means a permissions-only pass with nothing to write.
    property string pending: ""
    onStarted: {
      var payload = recentsWriter.pending
      recentsWriter.pending = ""
      // One line is the whole payload: JSON.stringify never emits a raw
      // newline, and readline() needs no end-of-stdin from the writer.
      recentsWriter.write(payload + "\n")
    }
    // A write that lands mid-run waits for the exit instead of being lost.
    onExited: { if (recentsWriter.pending !== "") recentsWriter.running = true }
  }

  // Bring a recents file left behind by an earlier release back to owner
  // only. A queued or running write locks it down anyway, so don't stack a
  // second pass on top of one.
  function protectRecentsFile() {
    if (recentsWriter.running || recentsWriter.pending !== "") return
    recentsWriter.running = true
  }

  // Rapid launches coalesce: only the newest list is ever written, and a
  // helper that is already running picks it up when it exits.
  function writeRecents(content) {
    recentsWriter.pending = content
    if (!recentsWriter.running) recentsWriter.running = true
  }

  function recordRecent(kind, id) {
    var key = String(id || "")
    if (!kind || !key) return
    var list = [{ k: kind, id: key }]
    for (var i = 0; i < root.recentEntries.length && list.length < root.recentMax; i++) {
      var e = root.recentEntries[i]
      if (!e || !e.id || (e.k === kind && e.id === key)) continue
      list.push({ k: e.k === "action" ? "action" : "app", id: String(e.id) })
    }
    root.recentEntries = list
    root.writeRecents(JSON.stringify(list))
    if (root.rowsLoaded) root.rebuildRecentRows()
  }

  // Empty the global Recent list (editor "Clear recent"). The Recent wedge
  // hides itself once its rows rebuild to nothing.
  function clearRecent() {
    root.recentEntries = []
    root.writeRecents("[]")
    if (root.rowsLoaded) root.rebuildRecentRows()
  }

  // Recent duplicates launch their origin: map a recent row back to the
  // entry that should be recorded (and moved to the front).
  function recordEntryLaunch(entry) {
    if (!entry) return
    if (entry.kind === "app") {
      if (entry.appId) root.recordRecent("app", entry.appId)
    } else if (entry.kind === "action" && entry.action) {
      var id = (entry.generated && entry.parent === "recent" && entry.origin) ? entry.origin : entry.id
      if (id) root.recordRecent("action", id)
    }
  }

  // The Recent submenu itself, injected under root right after Apps so it
  // reads as a sibling wedge. An empty Recent hides on its own: a menu
  // without a provider and with no visible children is invisible.
  function ensureRecentMenu() {
    if (!root.rowsLoaded || root.items["recent"]) return
    var menu = {
      id: "recent", parent: "root", kind: "menu",
      icon: root.recentMenuIcon, iconFont: Style.fontFamily, appIcon: "", appId: "",
      label: "Recent", title: "",
      target: "", description: "", action: "",
      provider: "", aliases: [], when: "", checked: "", order: 0,
      generated: true
    }
    var items = ({})
    for (var k in root.items) items[k] = root.items[k]
    items["recent"] = menu
    var order = root.itemOrder.slice()
    var at = order.indexOf("apps")
    if (at >= 0) order.splice(at + 1, 0, "recent")
    else order.push("recent")
    menu.order = order.length
    root.items = items
    root.itemOrder = order
  }

  // Recent app duplicates resolve through appInfoById, which only exists
  // after the Apps enumeration lands. Apps is lazily enumerated on first
  // open of the Apps wedge, so without help Recent would stay empty until
  // the user opens Apps first. Kick off that enumeration whenever a recent
  // app id has no cached info; the enumeration's merge calls back into
  // rebuildRecentRows, so the rows fill in on their own.
  function ensureAppsForRecent() {
    if (!root.rowsLoaded) return
    var need = false
    for (var i = 0; i < root.recentEntries.length; i++) {
      var e = root.recentEntries[i]
      if (!e || !e.id) continue
      if (e.k === "app" && !root.appInfoById[e.id]) { need = true; break }
    }
    if (!need) return
    if (!root.item("apps") || root.providersLoaded["apps"]) return
    if (providerProc.running) {
      if (root.providerQueue.indexOf("apps") < 0) root.providerQueue = root.providerQueue.concat(["apps"])
      return
    }
    root.startProviderForMenu("apps")
  }

  // Rebuild the children of the global Recent menu from recentEntries, most
  // recent first. Unresolvable entries (uninstalled apps, removed or hidden
  // menu items) are skipped; launching a duplicate re-records its origin.
  function rebuildRecentRows() {
    if (!root.rowsLoaded) return
    root.ensureRecentMenu()
    root.ensureAppsForRecent()
    var rows = []
    var taken = ({})
    for (var i = 0; i < root.recentEntries.length; i++) {
      var e = root.recentEntries[i]
      if (!e || !e.id) continue
      if (e.k === "app") {
        var info = root.appInfoById[e.id]
        if (!info) continue
        var appRowId = "recent.app." + e.id
        if (taken[appRowId]) continue
        taken[appRowId] = true
        rows.push({
          id: appRowId, parent: "recent", kind: "app",
          icon: "", appIcon: info.icon, appId: e.id,
          label: info.label, title: "",
          target: "", description: info.description, action: "",
          provider: "", aliases: info.aliases || [], when: "", checked: "", order: 0,
          generated: true
        })
      } else {
        var src = root.items[e.id]
        if (!src || src.kind !== "action" || !src.action) continue
        if (src.generated && src.parent === "recent") continue
        var actRowId = "recent." + e.id
        if (taken[actRowId]) continue
        taken[actRowId] = true
        rows.push({
          id: actRowId, parent: "recent", kind: "action",
          icon: src.icon, iconFont: src.iconFont || "", appIcon: "", appId: "",
          label: src.label, title: "",
          target: "", description: src.description || "", action: src.action,
          provider: "", aliases: src.aliases || [], when: src.when || "", checked: src.checked || "", order: 0,
          generated: true, origin: e.id
        })
      }
    }
    var merged = WheelModel.swapProviderRows(root.items, root.itemOrder, "recent", rows)
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    if (root.opened) { root.rebuildWheel(); root.retryPendingProviderRoute(); root.wheelSerial++ }
  }

  function launchApp(appId, label) {
    root.recordRecent("app", appId)
    if (root.appLibrary) { root.appLibrary.launch(appId, label); return }
    Util.execDetached("uwsm-app -- gtk-launch " + Util.shellQuote(String(appId || "") + ".desktop"))
  }

  // ---- wheel editor ----
  // Raw (un-normalized) user dict, mirrored from the extension file so the
  // editor round-trips unknown keys (target, provider, aliases, when...).
  function parseRawMenuJsonc(raw) {
    var stripped = WheelModel.stripJsonc(raw)
    if (!stripped.trim()) return {}
    var parsed
    try { parsed = JSON.parse(stripped) } catch (e) { return {} }
    if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) return {}
    var source = (parsed.items && typeof parsed.items === "object" && !Array.isArray(parsed.items))
      ? parsed.items : parsed
    var out = ({})
    for (var id in source) {
      var entry = source[id]
      if (!entry || typeof entry !== "object" || Array.isArray(entry)) continue
      out[id] = entry
    }
    return out
  }

  function openEditor() {
    root.disarmLaunchExit()
    // A late dmenu result write must not close the editor opened after it.
    root.requestSerial += 1
    if (!root.rowsLoaded) { root.editorPending = true; root.opened = true; return }
    root.editorPending = false
    root.editorOpen = true
    root.editorFormOpen = false
    root.editorEditingId = ""
    root.editorError = ""
    root.editorMenu = "root"
    root.opened = true
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }
  function closeEditor() {
    root.editorOpen = false
    root.editorFormOpen = false
    root.editorEditingId = ""
    root.editorError = ""
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }
  function editorRows() {
    var rows = []
    if (!root.rowsLoaded) return rows
    for (var i = 0; i < root.itemOrder.length; i++) {
      var child = root.item(root.itemOrder[i])
      if (!child || child.parent !== root.editorMenu) continue
      rows.push(child)
    }
    return rows
  }
  function editorBadge(entry) {
    if (!entry) return ""
    if (entry.generated) return "auto"
    if (!root.defaultIds[entry.id]) return "custom"
    var raw = root.userRawItems[entry.id]
    if (raw && String(raw.when).toLowerCase() === "false") return "hidden"
    if (raw) return "custom"
    return "stock"
  }
  function editorDelLabel(entry) {
    var badge = root.editorBadge(entry)
    if (badge === "hidden") return "Unhide"
    if (badge === "custom") return "Delete"
    return "Hide"
  }
  function editorBack() {
    if (root.editorFormOpen) { root.editorFormOpen = false; root.editorError = ""; return }
    if (root.editorMenu !== "root") {
      var cur = root.item(root.editorMenu)
      root.editorMenu = (cur && cur.parent) ? cur.parent : "root"
      return
    }
    root.closeEditor()
  }
  function beginEditorAdd() {
    root.editorEditingId = ""
    root.editorLockKind = false
    root.editorIsActionForm = true
    root.editorError = ""
    editorLabelField.text = ""
    editorIconField.text = ""
    editorCommandField.text = ""
    root.editorFormOpen = true
    Qt.callLater(function() { editorLabelField.forceActiveFocus() })
  }
  function beginEditorEdit(id) {
    var entry = root.item(id)
    if (!entry || entry.generated) return
    root.editorEditingId = id
    root.editorLockKind = !!root.defaultIds[id]
    root.editorIsActionForm = (entry.kind === "action")
    root.editorError = ""
    editorLabelField.text = entry.label === id ? "" : (entry.label || "")
    editorIconField.text = entry.icon || ""
    editorCommandField.text = entry.action || ""
    root.editorFormOpen = true
    Qt.callLater(function() { editorLabelField.forceActiveFocus() })
  }
  // Normalized user entries overwrite stock per-key, with absent keys
  // reading as "" — so an override that only changes the icon would wipe
  // provider/target/aliases/iconFont (killing e.g. the fonts provider or
  // alias routes). The form manages icon/label/action/when; every other
  // stock key passes through verbatim into the override.
  function stockPassthrough(id, upd) {
    var src = root.item(id)
    if (!src) return upd
    // "when" rides along too: an explicit "false" (hide) is already set by
    // the caller and wins; otherwise the stock guard is preserved.
    var keys = ["target", "provider", "title", "description", "aliases", "checked", "iconFont", "when"]
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i]
      if (upd[k] === undefined) {
        var v = src[k]
        if (v === undefined || v === "") continue
        if (Array.isArray(v) && v.length === 0) continue
        upd[k] = v
      }
    }
    return upd
  }

  function saveEditorForm() {
    var label = editorLabelField.text.trim()
    var icon = editorIconField.text.trim()
    var command = editorCommandField.text.trim()
    var isAction = root.editorIsActionForm
    if (!label) { root.editorError = "Label is required."; return }
    if (isAction && !command) { root.editorError = "Command is required for actions."; return }
    if (!root.editorEditingId) {
      var base = WheelModel.slugify(label)
      var prefix = root.editorMenu === "root" ? "" : root.editorMenu + "."
      var nid = prefix + base
      var n = 2
      while (root.items[nid] || root.userRawItems[nid]) { nid = prefix + base + "-" + n; n++ }
      var fresh = { icon: icon, label: label }
      if (isAction) fresh.action = command
      var next = {}
      for (var k in root.userRawItems) next[k] = root.userRawItems[k]
      next[nid] = fresh
      root.userRawItems = next
      root.refreshModelFromRaw()
      root.applyUserFileOps([{ t: "set", id: nid, value: fresh }])
    } else {
      var id = root.editorEditingId
      var prev = root.userRawItems[id] || {}
      var upd = {}
      for (var k2 in prev) upd[k2] = prev[k2]
      upd.icon = icon
      upd.label = label
      if (isAction) {
        if (!root.editorLockKind || (root.item(id) && root.item(id).kind === "action")) upd.action = command
        delete upd.target
      } else if (!root.editorLockKind) {
        delete upd.action
      }
      if (root.editorLockKind) upd = root.stockPassthrough(id, upd)
      var next2 = {}
      for (var k3 in root.userRawItems) next2[k3] = root.userRawItems[k3]
      next2[id] = upd
      root.userRawItems = next2
      root.refreshModelFromRaw()
      root.applyUserFileOps([{ t: "set", id: id, value: upd }])
    }
    if (!root.editorError) {
      root.editorFormOpen = false
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
    }
  }
  function deleteEditorItem(id) {
    var entry = root.item(id)
    if (!entry || entry.generated) return
    var isStock = !!root.defaultIds[id]
    var ops = []
    var next = {}
    for (var k in root.userRawItems) {
      // Custom subtrees go with their root; stock hides keep descendants.
      if (k === id || (!isStock && k.indexOf(id + ".") === 0)) {
        ops.push({ t: "remove", id: k })
        continue
      }
      next[k] = root.userRawItems[k]
    }
    if (isStock) {
      var kept = {}
      var prev = root.userRawItems[id] || {}
      for (var k2 in prev) kept[k2] = prev[k2]
      kept.when = "false"
      next[id] = root.stockPassthrough(id, kept)
      ops.push({ t: "set", id: id, value: next[id] })
    }
    root.userRawItems = next
    root.refreshModelFromRaw()
    root.applyUserFileOps(ops)
  }
  function unhideEditorItem(id) {
    var prev = root.userRawItems[id] || {}
    var upd = {}
    var hasOther = false
    for (var k in prev) {
      if (k === "when") continue
      upd[k] = prev[k]
      hasOther = true
    }
    var next = {}
    for (var k2 in root.userRawItems) next[k2] = root.userRawItems[k2]
    if (hasOther) {
      next[id] = upd
      root.userRawItems = next
      root.refreshModelFromRaw()
      root.applyUserFileOps([{ t: "set", id: id, value: upd }])
    } else {
      delete next[id]
      root.userRawItems = next
      root.refreshModelFromRaw()
      root.applyUserFileOps([{ t: "remove", id: id }])
    }
  }
  // ---- surgical user-file edits ----
  // The extension file is shared with other tools (and hand-written
  // comments), so the editor never rewrites it wholesale. Instead each
  // save resolves minimal text spans (one entry value, or an insert
  // point) against the last loaded text and patches those bytes only.
  // Unknown shapes (e.g. an {"items":{}} wrapper) abort safely rather
  // than risk destroying content.
  function scanJsoncSpans(text) {
    // Returns { rootStart, rootEnd, entries: [{id, keyStart, valStart,
    // valEnd}] } for a flat top-level object, or null. Strings, escapes
    // and // plus /* */ comments are skipped while scanning.
    var n = text.length
    var i = 0
    function skipSpace() {
      while (i < n) {
        var c = text.charAt(i)
        if (c === " " || c === "\t" || c === "\n" || c === "\r") { i++; continue }
        if (c === "/" && i + 1 < n && text.charAt(i + 1) === "/") {
          while (i < n && text.charAt(i) !== "\n") i++
          continue
        }
        if (c === "/" && i + 1 < n && text.charAt(i + 1) === "*") {
          i += 2
          while (i + 1 < n && !(text.charAt(i) === "*" && text.charAt(i + 1) === "/")) i++
          i += 2
          continue
        }
        break
      }
    }
    function parseStr() {
      var out = ""
      i++ // opening quote
      while (i < n) {
        var c = text.charAt(i)
        if (c === "\\" && i + 1 < n) { out += c + text.charAt(i + 1); i += 2; continue }
        if (c === '"') { i++; return out }
        if (c === "\n") return null
        out += c
        i++
      }
      return null
    }
    function skipVal() {
      // Value starts at i. Returns exclusive end offset.
      skipSpace()
      if (i >= n) return i
      var c = text.charAt(i)
      if (c === "{" || c === "[") {
        var open = c
        var close = c === "{" ? "}" : "]"
        var depth = 0
        while (i < n) {
          var d = text.charAt(i)
          if (d === '"') { if (parseStr() === null) return i }
          else if (d === "/" && i + 1 < n && text.charAt(i + 1) === "/") {
            while (i < n && text.charAt(i) !== "\n") i++
          } else if (d === "/" && i + 1 < n && text.charAt(i + 1) === "*") {
            i += 2
            while (i + 1 < n && !(text.charAt(i) === "*" && text.charAt(i + 1) === "/")) i++
            i += 2
          } else if (d === open) { depth++; i++ }
          else if (d === close) { depth--; i++; if (depth === 0) return i }
          else i++
        }
        return i
      }
      if (c === '"') { parseStr(); return i }
      while (i < n && ",}]".indexOf(text.charAt(i)) < 0) i++
      return i
    }
    skipSpace()
    if (i >= n || text.charAt(i) !== "{") return null
    var rootStart = i
    var depth = 0
    var entries = []
    var seenKey = false
    i++ // consume root {
    depth = 1
    while (i < n) {
      skipSpace()
      if (i >= n) break
      var ch = text.charAt(i)
      if (ch === '"') {
        var keyStart = i
        var key = parseStr()
        if (key === null) return null
        var afterKey = i
        skipSpace()
        if (i >= n || text.charAt(i) !== ":") {
          // Not a key (string inside an unexpected spot): give up.
          return null
        }
        i++ // colon
        var valStart = i
        var valEnd = skipVal()
        // Only depth-1 keys count; nested strings never surface here
        // because skipVal consumes whole values.
        entries.push({ id: key, keyStart: keyStart, valStart: valStart, valEnd: valEnd })
        seenKey = true
        skipSpace()
        if (i < n && text.charAt(i) === ",") { i++; continue }
        if (i < n && text.charAt(i) === "}") { i++; return { rootStart: rootStart, rootEnd: i, entries: entries } }
        return null
      } else if (ch === "}") {
        i++
        return { rootStart: rootStart, rootEnd: i, entries: entries }
      } else if (ch === ",") {
        i++
        continue
      } else {
        return null
      }
    }
    return null
  }

  function stringifyEntryValue(value) {
    var lines = JSON.stringify(value, null, 2).split("\n")
    for (var i = 1; i < lines.length; i++) lines[i] = "  " + lines[i]
    return lines.join("\n")
  }

  function planUserFileOps(text, ops) {
    // Resolve every op to concrete ranges against the ORIGINAL text, then
    // apply back-to-front so offsets stay valid. Returns the new text, or
    // null when the shape is unexpected (caller aborts, never rewrites).
    var scan = root.scanJsoncSpans(text)
    if (!scan) return null
    var byId = ({})
    for (var e = 0; e < scan.entries.length; e++) byId[scan.entries[e].id] = scan.entries[e]
    // Refuse the {"items":{}} wrapper and friends: only flat objects here.
    if (scan.entries.length === 1 && scan.entries[0].id === "items") return null
    var edits = []
    for (var o = 0; o < ops.length; o++) {
      var op = ops[o]
      if (op.t === "set") {
        var span = byId[op.id]
        var rendered = root.stringifyEntryValue(op.value)
        if (span) {
          edits.push({ start: span.valStart, end: span.valEnd, text: rendered })
        } else {
          var insertAt = scan.rootEnd - 1
          var head = scan.entries.length === 0 ? "{\n  " : ",\n  "
          // Empty object: replace the void between braces.
          if (scan.entries.length === 0) {
            edits.push({ start: scan.rootStart + 1, end: scan.rootEnd - 1, text: "\n  " + JSON.stringify(op.id) + ": " + rendered + "\n" })
          } else {
            edits.push({ start: insertAt, end: insertAt, text: head + JSON.stringify(op.id) + ": " + rendered + "\n" })
          }
        }
      } else if (op.t === "remove") {
        var gone = byId[op.id]
        if (!gone) continue
        var rs = gone.keyStart
        var re = gone.valEnd
        // Swallow one adjacent comma so no dangling "," remains.
        var b = rs - 1
        while (b >= 0 && " \t\n\r".indexOf(text.charAt(b)) >= 0) b--
        if (b >= 0 && text.charAt(b) === ",") {
          rs = b
        } else {
          var f = re
          while (f < text.length && " \t\n\r".indexOf(text.charAt(f)) >= 0) f++
          if (f < text.length && text.charAt(f) === ",") re = f + 1
        }
        // Collapse the vacated line(s): extend to line boundaries when the
        // remainder of those lines is whitespace only, so no blank gap
        // stays behind in the file.
        var ls = rs
        while (ls > 0 && text.charAt(ls - 1) !== "\n") ls--
        var preWs = true
        for (var w = ls; w < rs; w++) {
          if (" \t".indexOf(text.charAt(w)) < 0) { preWs = false; break }
        }
        var g = re
        while (g < text.length && (text.charAt(g) === " " || text.charAt(g) === "\t")) g++
        if (preWs) rs = ls
        if (g < text.length && text.charAt(g) === "\n") re = g + 1
        edits.push({ start: rs, end: re, text: "" })
      }
    }
    edits.sort(function(a, b) { return b.start - a.start })
    var out = text
    for (var k = 0; k < edits.length; k++) {
      out = out.slice(0, edits[k].start) + edits[k].text + out.slice(edits[k].end)
    }
    return out
  }

  function applyUserFileOps(ops) {
    var text = ""
    try { text = String(userMenuFile.text() || "") } catch (e) { text = "" }
    for (var i = 0; i < ops.length; i++) {
      if (ops[i].t === "set-design") {
        var des = ops[i].value
        if (!text.trim()) {
          var fresh = { settings: { wheelDesign: des } }
          try { userMenuFile.setText(JSON.stringify(fresh, null, 2) + "\n") } catch (e2) {}
          return
        }
        // Try inserting or replacing wheelDesign in top-level settings object
        if (text.indexOf("settings") >= 0) {
          text = text.replace(/"wheelDesign"\s*:\s*"[^"]*"/, '"wheelDesign": "' + des + '"')
          if (text.indexOf("wheelDesign") < 0) {
            text = text.replace(/"settings"\s*:\s*\{/, '{\n    "settings": {\n      "wheelDesign": "' + des + '",')
          }
        } else {
          text = text.replace(/\{/, '{\n  "settings": {\n    "wheelDesign": "' + des + '"\n  },')
        }
        try { userMenuFile.setText(text) } catch (e3) {}
        return
      }
    }
    if (!text.trim()) {
      // No file yet: build a fresh flat object from set-ops.
      var fresh = {}
      for (var i = 0; i < ops.length; i++) {
        if (ops[i].t === "set") fresh[ops[i].id] = ops[i].value
      }
      try {
        userMenuFile.setText(JSON.stringify(fresh, null, 2) + "\n")
      } catch (e2) { root.editorError = "Could not write menu file." }
      return
    }
    var planned = root.planUserFileOps(text, ops)
    if (planned === null || planned === undefined) {
      root.editorError = "Could not safely edit menu file (unexpected layout)."
      return
    }
    try {
      userMenuFile.setText(planned)
      // NOTE: no immediate reload() here on purpose. A re-read racing the
      // async write can load pre-write content and clobber the optimistic
      // model below; the watcher round-trip (or the next summon) confirms.
    } catch (e3) { root.editorError = "Could not write menu file." }
  }

  // Rebuild the derived model straight from the edited raw dict instead of
  // waiting for the file round-trip: editor saves become visible instantly
  // and can never be clobbered by a stale read.
  function refreshModelFromRaw() {
    var arr = []
    for (var id in root.userRawItems) {
      var raw = root.userRawItems[id]
      if (!raw || typeof raw !== "object" || Array.isArray(raw)) continue
      arr.push(WheelModel.normalizeItem(id, raw))
    }
    root.userMenuItems = arr
    root.rebuildItemsFromSources()
  }


  function mergeProviderRows(rows, menuId, providerKey) {
    var spec = root.providers[providerKey]
    if (!spec) return
    var lines = String(rows || "").split("\n")
    var providerRows = []
    var takenIds = ({})
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (!line) continue
      var parts = line.split("\t")
      var rawLabel = parts[0] || ""
      // Snapshot rows are "Snapshot N (description)"; split the human title
      // from the long description the same way the stock menu does.
      var titleParts = providerKey === "snapshots"
        ? WheelModel.snapshotTitleParts(rawLabel) : [rawLabel, ""]
      var label = spec.labelFor ? spec.labelFor(titleParts[0]) : titleParts[0]
      var value = parts[1] || rawLabel || ""
      var current = parts[2] || ""
      if (!label) continue
      // Distinct values can slugify alike — Fira Code and Fira-Code both give
      // fira-code — and a repeated id is dropped, which would silently lose a
      // row from the list. Nudge it until it is the row's own.
      var rowId = menuId + "." + root.slugify(value)
      while (takenIds[rowId]) rowId += "-"
      takenIds[rowId] = true
      providerRows.push({
        id: rowId, parent: menuId, kind: "action",
        icon: (value === current) ? "✓" : (spec.icon || ""),
        label: label, title: "", target: "", description: titleParts[1],
        snapshotTitle: providerKey === "snapshots" ? rawLabel : "",
        action: spec.actionFor(value),
        provider: "", aliases: [], when: "", checked: "", order: 0,
        // A fourth field is a search-only name (languages ship their English
        // name); the raw label stays searchable too when labelFor rewrote it.
        searchTerms: (parts[3] ? [parts[3]] : []).concat(label !== rawLabel ? [rawLabel] : []),
        generated: true
      })
    }
    var merged = WheelModel.swapProviderRows(root.items, root.itemOrder, menuId, providerRows)
    root.items = merged.items
    root.itemOrder = merged.itemOrder
    root.rebuildRecentRows()
  }

  function startNextProvider() {
    if (providerProc.running) return
    while (root.providerQueue.length > 0) {
      var id = root.providerQueue.shift()
      var entry = root.item(id)
      if (!entry || !entry.provider || root.providersLoaded[id]) continue
      root.startProviderForMenu(id)
      return
    }
  }

  function invalidateVolatileProvider(id) {
    var entry = root.item(id)
    var spec = entry && entry.provider ? root.providers[entry.provider] : null
    if (spec && spec.volatile) root.providersLoaded[id] = false
  }

  function loadProviderForMenu(id) {
    if (id === "recent") { root.ensureAppsForRecent(); return }
    var entry = root.item(id)
    if (!entry || !entry.provider || root.providersLoaded[id]) return
    if (entry.provider === "apps") { root.startProviderForMenu(id); return }
    if (providerProc.running) {
      if (root.providerQueue.indexOf(id) < 0) root.providerQueue = root.providerQueue.concat([id])
      return
    }
    root.startProviderForMenu(id)
  }

  // ---- guards (batched bash, same as omarchy.menu) ----
  function evaluateGuards() {
    if (guardProc.running) { root.guardsPending = true; return }
    root.guardsPending = false
    var script = WheelModel.guardScript(root.items)
    if (!script) { root.whenResults = ({}); root.checkedResults = ({}); root.disabledResults = ({}); root.rebuildWheel(); return }
    guardProc.collected = ""
    guardProc.command = ["bash", "-lc", script]
    guardProc.running = true
  }

  Process {
    id: providerProc
    property string menuId: ""
    property string providerKey: ""
    property string collected: ""
    property int revision: 0
    stdout: SplitParser {
      onRead: function(data) { providerProc.collected += data + "\n" }
    }
    onExited: {
      if (providerProc.revision === root.providerRevision) {
        if (providerProc.providerKey === "apps" && !root.appLibrary)
          root.mergeAppsBash(providerProc.collected, providerProc.menuId)
        else
          root.mergeProviderRows(providerProc.collected, providerProc.menuId, providerProc.providerKey)
      }
      root.startNextProvider()
    }
  }

  Process {
    id: iconIndexScan
    command: ["bash", "-c", root.iconIndexScanCommand()]
    stdout: SplitParser { onRead: function(line) { root.indexIconLine(line) } }
    onStarted: { root.pendingIconIndex = ({}); root.pendingIconScore = ({}) }
    // Swapping the property re-evaluates every iconSourceFor() binding, so
    // newly found icons pop in without rebuilding the rows.
    onExited: {
      root.iconIndex = root.pendingIconIndex
      root.iconIndexScanned = true
    }
  }

  // One grace period covers the gap between `shell` injection and
  // `shell.appLibrary` being populated. After it, a host that still has no
  // facade gets the private index; a facade-equipped host never scans.
  Timer {
    id: iconIndexGrace
    interval: 1500
    repeat: false
    running: true
    onTriggered: {
      root.iconIndexGraceElapsed = true
      root.refreshIconIndex()
    }
  }

  Process {
    id: hiddenEntryScan
    property string collected: ""
    command: ["bash", "-c", root.hiddenEntryScanCommand()]
    stdout: SplitParser { onRead: function(line) { hiddenEntryScan.collected += line + "\n" } }
    onStarted: hiddenEntryScan.collected = ""
    onExited: {
      root.loadDesktopHiddenEntries(hiddenEntryScan.collected)
      root.hiddenEntriesScanned = true
    }
  }

  FileView {
    path: root.omarchyPath + "/default/omarchy/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadConfiguredHides(text())
    onFileChanged: root.loadConfiguredHides(text())
    onLoadFailed: root.loadConfiguredHides("")
  }

  // ---- dmenu request plumbing ----
  // Each --on-change toggle queues its command; the queue keeps the last
  // confirmed selection so a failed change restores the checkmarks instead
  // of leaving the list claiming something the system refused.
  Process {
    id: selectionProc
    property int serial: 0
    property string changeKey: ""
    property var selected: []
    property var queue: []
    property string collected: ""

    function requestedSelection() {
      for (var i = queue.length - 1; i >= 0; i--) {
        if (queue[i].key === root.dmenuChangeKey) return queue[i].selected
      }
      if (running && changeKey === root.dmenuChangeKey) return selected
      return root.dmenuSelected
    }

    function enqueue(values) {
      var nextSelected = WheelModel.dmenuSelections(root.dmenuOptions, values, true)
      queue = queue.concat([{
        serial: root.requestSerial, key: root.dmenuChangeKey, selected: nextSelected,
        command: root.dmenuOnChange.concat([JSON.stringify(nextSelected)])
      }])
      if (!running) startNext()
    }

    function startNext() {
      if (queue.length === 0) return
      var change = queue[0]
      queue = queue.slice(1)
      serial = change.serial
      changeKey = change.key
      selected = change.selected
      collected = ""
      command = change.command
      running = true
    }

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: selectionProc.collected = text
    }
    onExited: function(exitCode) {
      if (changeKey === root.dmenuChangeKey && root.dmenuActive && root.dmenuOnChange.length > 0) {
        if (exitCode === 0) {
          var applied = selected
          if (collected.trim()) {
            try { applied = JSON.parse(collected) } catch (error) { applied = root.dmenuSelected }
          }
          if (Array.isArray(applied))
            root.dmenuSelected = WheelModel.dmenuSelections(root.dmenuOptions, applied, true)
          root.dmenuSaved = root.dmenuSelected
        } else {
          root.dmenuSelected = root.dmenuSaved
        }
        root.updateDmenuChecks()
      }
      startNext()
    }
  }

  Process {
    id: resultProc
    onExited: {
      if (root.applySerial === root.requestSerial)
        root.opened = false
    }
  }

  // Keep keybinding records warm so SUPER+K opens on the first frame with no
  // subprocess in the open path. Refreshed on every real open too.
  Process {
    id: keybindingsProc
    property string collected: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: keybindingsProc.collected = text
    }
    onExited: function(exitCode, exitStatus) {
      if (exitCode === 0 && exitStatus === 0 && keybindingsProc.collected.length > 0) {
        var firstLoad = !root.keybindingsLoaded
        if (keybindingsProc.collected !== root.keybindingsRaw) {
          var parsed = WheelModel.parseKeybindingsRecords(keybindingsProc.collected)
          root.keybindingsRaw = keybindingsProc.collected
          root.keybindingsEntries = parsed.entries
          root.keybindingsOptions = parsed.options
          root.keybindingsLoaded = true
          if (root.opened && root.mode === "keybindings") {
            root.dmenuOptions = root.keybindingsOptions
            root.rebuildDmenuRows()
          }
        } else if (firstLoad) {
          root.keybindingsLoaded = true
        }
      }
      if (root.keybindingsRefreshPending) Qt.callLater(function() { root.refreshKeybindings() })
    }
  }

  Timer {
    id: keybindingsPreloadTimer
    interval: 1000
    repeat: false
    running: true
    onTriggered: root.refreshKeybindings()
  }

  Process {
    id: guardProc
    property string collected: ""
    stdout: SplitParser {
      onRead: function(data) { guardProc.collected += data + "\n" }
    }
    onExited: function(exitCode, exitStatus) {
      if (exitCode !== 0 || exitStatus !== 0) {
        if (root.guardsPending) Qt.callLater(function() { root.evaluateGuards() })
        return
      }
      var nextWhen = ({})
      var nextChecked = ({})
      var nextDisabled = ({})
      var lines = guardProc.collected.split("\n")
      for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim()
        if (!line) continue
        var colon = line.lastIndexOf(":")
        if (colon < 0) continue
        var value = line.substring(colon + 1) === "1"
        var rest = line.substring(0, colon)
        var tagAt = rest.lastIndexOf(":")
        if (tagAt < 0) continue
        var gid = rest.substring(0, tagAt)
        var tag = rest.substring(tagAt + 1)
        if (tag === "w") nextWhen[gid] = value
        else if (tag === "c") nextChecked[gid] = value
        else if (tag === "d") nextDisabled[gid] = value
      }
      root.whenResults = nextWhen
      root.checkedResults = nextChecked
      root.disabledResults = nextDisabled
      if (root.opened) { root.rebuildWheel(); root.wheelSerial++ }
      if (root.guardsPending) Qt.callLater(function() { root.evaluateGuards() })
    }
  }

  Connections {
    target: root.appLibrary
    function onAppsChanged() {
      if (root.providersLoaded["apps"]) root.mergeAppRows()
    }
  }

  FileView {
    id: defaultMenuFile
    path: root.defaultMenuPath
    watchChanges: true
    printErrors: false
    onLoaded: { root.defaultMenuItems = WheelModel.keepMenuRows(root.defaultMenuItems, text(), true); root.defaultReported = true; root.rebuildItemsFromSources() }
    onLoadFailed: { root.defaultMenuItems = []; root.defaultReported = true; root.rebuildItemsFromSources() }
    onFileChanged: reload()
  }
  FileView {
    id: userMenuFile
    path: root.userMenuPath
    watchChanges: true
    printErrors: false
    onLoaded: {
      root.userMenuItems = WheelModel.keepMenuRows(root.userMenuItems, text(), false)
      root.userRawItems = root.parseRawMenuJsonc(text())
      // Check top-level settings for wheelDesign
      try {
        var str = WheelModel.stripJsonc(text())
        var obj = JSON.parse(str)
        if (obj && obj.settings && typeof obj.settings.wheelDesign === "string") {
          root.wheelDesign = obj.settings.wheelDesign
        }
      } catch (e) {}
      root.userReported = true
      root.rebuildItemsFromSources()
    }
    onLoadFailed: { root.userMenuItems = []; root.userRawItems = ({}); root.userReported = true; root.rebuildItemsFromSources() }
    onFileChanged: reload()
  }

  // ---- wheel surface ----
  PanelWindow {
    id: panel
    visible: root.opened && (root.dmenuActive || root.rowsLoaded)
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    WlrLayershell.namespace: "oma-wheel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
    exclusionMode: ExclusionMode.Ignore

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }
    MouseArea {
      anchors.fill: parent
      onClicked: root.cancel()
    }

    // Breadcrumb above the wheel.
    Column {
      id: breadcrumb
      visible: !root.dmenuActive
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.top
      anchors.topMargin: Style.gapsOut + Style.space(24)
      spacing: Style.space(4)
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.activePath() || "Omarchy"
        color: root.foreground
        opacity: 0.6
        font.family: Style.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: root.filterText.trim() ? ("⌕ " + root.filterText) : (root.activeTitle() + "…")
        color: root.foreground
        font.family: Style.fontFamily
        font.pixelSize: Style.font.title
        font.weight: Font.Medium
      }
    }

    Item {
      id: wheelHolder
      width: root.wheelSize
      height: root.wheelSize
      visible: !root.dmenuActive
      anchors.centerIn: parent
      transformOrigin: Item.Center

      // Launch exit: wheel shrinks + fades while the shockwave expands,
      // then the panel closes. Dismissals (Esc/scrim) stay instant.
      ParallelAnimation {
        id: exitAnim
        NumberAnimation { target: wheelHolder; property: "scale"; to: 0.9; duration: 190; easing.type: Easing.InQuad }
        NumberAnimation { target: wheelHolder; property: "opacity"; to: 0; duration: 190; easing.type: Easing.InQuad }
        NumberAnimation { target: root; property: "shockT"; from: 0; to: 1; duration: 170; easing.type: Easing.OutCubic }
        onFinished: {
          root.launchFlashing = false
          root.cancel()
        }
      }

      // Menu-change settle, island-style (guilhermerisu/island, MIT):
      // geometry morphs with a soft landing while content fades in —
      // island's morph curve [0.22,0.8,0.24,1], relaxed run so the ring
      // blooms rather than snaps. Exaggerated vs island (bigger scale
      // range) so the transition reads on a full ring.
      NumberAnimation {
        id: menuAnim
        target: root
        property: "menuT"
        to: 1
        duration: 420
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.22, 0.8, 0.24, 1, 1, 1]
      }

      // Menu-change transition: ring sectors + icons morph and fade as one
      // (island morphs width/height/corners together). Same-size container
      // so wedge geometry and mouse math are untouched; the launch exit
      // animation stays on wheelHolder and composes with this.
      Item {
        id: ringContent
        anchors.fill: parent
        transformOrigin: Item.Center
        scale: 0.82 + 0.18 * root.menuT
        // Floor keeps the snap frame from flashing fully invisible.
        opacity: 0.25 + 0.75 * root.menuT

      Canvas {
        id: baseRing
        anchors.fill: parent
        property int serial: root.wheelSerial
        property color bg: root.background
        property color bd: root.border
        property string design: root.wheelDesign
        onSerialChanged: requestPaint()
        onBgChanged: requestPaint()
        onBdChanged: requestPaint()
        onDesignChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          var cx = width / 2, cy = height / 2
          var n = root.currentRows.length
          if (root.wheelDesign === "witcher3") {
            ctx.beginPath()
            ctx.arc(cx, cy, root.wheelRadius, 0, Math.PI * 2)
            ctx.strokeStyle = root.border
            ctx.lineWidth = Math.max(1, Style.space(2))
            ctx.fillStyle = Util.alpha(root.background, 0.45)
            ctx.fill()
            ctx.stroke()

            for (var i = 0; i < n; i++) {
              var rad = root.centerDeg(i) * Math.PI / 180
              var mx = cx + Math.cos(rad) * root.iconRingR
              var my = cy + Math.sin(rad) * root.iconRingR
              ctx.beginPath()
              ctx.arc(mx, my, root.iconBox * 0.55, 0, Math.PI * 2)
              var dimmed = root.filterText.trim() && root.currentRows[i] && root.ringMatchMap[root.currentRows[i].id] !== true
              ctx.fillStyle = Util.alpha(root.background, dimmed ? 0.3 : 0.85)
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(2))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
          } else {
            if (n === 0) {
              ctx.beginPath()
              ctx.arc(cx, cy, root.wheelRadius, 0, Math.PI * 2)
              ctx.fillStyle = Util.alpha(root.background, 0.68)
              ctx.fill()
              return
            }
            for (var i = 0; i < n; i++) {
              root.traceWedge(ctx, cx, cy, i, n)
              var dimmed = root.filterText.trim() && root.currentRows[i] && root.ringMatchMap[root.currentRows[i].id] !== true
              ctx.fillStyle = Util.alpha(root.background, dimmed ? 0.35 : 0.68)
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(1))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
          }
          ctx.beginPath()
          ctx.arc(cx, cy, root.hubRadius, 0, Math.PI * 2)
          ctx.fillStyle = Util.alpha(root.background, 0.85)
          ctx.fill()
          ctx.lineWidth = Math.max(1, Style.space(1))
          ctx.strokeStyle = root.border
          ctx.stroke()
        }
      }

      Canvas {
        id: glowRing
        anchors.fill: parent
        property int serial: root.wheelSerial
        property int hover: root.hoveredIndex
        property int press: root.pressedIndex
        property color sel: root.selectionFill
        property color acc: root.accent
        property color bd: root.border
        property string design: root.wheelDesign
        onSerialChanged: requestPaint()
        onHoverChanged: requestPaint()
        onPressChanged: requestPaint()
        onSelChanged: requestPaint()
        onAccChanged: requestPaint()
        onBdChanged: requestPaint()
        onDesignChanged: requestPaint()
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
          var ctx = getContext("2d")
          ctx.clearRect(0, 0, width, height)
          var cx = width / 2, cy = height / 2
          var n = root.currentRows.length
          if (n === 0) return
          if (root.wheelDesign === "witcher3") {
            var p = root.pressedIndex
            if (p >= 0 && p < n) {
              var rad = root.centerDeg(p) * Math.PI / 180
              var mx = cx + Math.cos(rad) * root.iconRingR
              var my = cy + Math.sin(rad) * root.iconRingR
              ctx.beginPath()
              ctx.arc(mx, my, root.iconBox * 0.55, 0, Math.PI * 2)
              ctx.fillStyle = root.accent
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(3))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
            var h = root.hoveredIndex
            if (h >= 0 && h < n && h !== p) {
              var rad = root.centerDeg(h) * Math.PI / 180
              var mx = cx + Math.cos(rad) * root.iconRingR
              var my = cy + Math.sin(rad) * root.iconRingR
              ctx.beginPath()
              ctx.arc(mx, my, root.iconBox * 0.55, 0, Math.PI * 2)
              ctx.fillStyle = root.selectionFill
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(2))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
          } else {
            var p = root.pressedIndex
            if (p >= 0 && p < n) {
              root.traceWedge(ctx, cx, cy, p, n)
              ctx.fillStyle = root.accent
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(3))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
            var h = root.hoveredIndex
            if (h >= 0 && h < n && h !== p) {
              root.traceWedge(ctx, cx, cy, h, n)
              ctx.fillStyle = root.selectionFill
              ctx.fill()
              ctx.lineWidth = Math.max(1, Style.space(2))
              ctx.strokeStyle = root.border
              ctx.stroke()
            }
          }
        }
      }

      // Expanding launch shockwave (visual only; plain rects never
      // swallow mouse events, so the wheel stays clickable beneath it).
      Rectangle {
        anchors.centerIn: parent
        width: root.hubRadius * 2 + root.shockT * (root.wheelRadius * 2 - root.hubRadius * 2)
        height: width
        radius: width / 2
        color: "transparent"
        border.color: Util.alpha(root.accent, (1 - root.shockT) * 0.8)
        border.width: Math.max(1, Style.space(3))
        visible: root.launchFlashing && root.shockT < 1
      }

      // Hover + click handling across the whole wheel.
      MouseArea {
        id: wheelMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onPositionChanged: function(mouse) {
          var idx = root.wedgeIndexAt(mouse.x, mouse.y, width / 2, height / 2)
          if (idx !== root.hoveredIndex) root.hoveredIndex = idx
        }
        onPressed: function(mouse) {
          if (mouse.button !== Qt.LeftButton) return
          var pressed = root.wedgeIndexAt(mouse.x, mouse.y, width / 2, height / 2)
          if (pressed >= 0) root.pressWedge(pressed)
        }
        onClicked: function(mouse) {
          // Right-click anywhere on the wheel opens the editor.
          if (mouse.button === Qt.RightButton) { root.openEditor(); return }
          var idx = root.wedgeIndexAt(mouse.x, mouse.y, width / 2, height / 2)
          if (idx >= 0) {
            root.hoveredIndex = idx
            root.activateIndex(idx)
            return
          }
          var dx = mouse.x - width / 2
          var dy = mouse.y - height / 2
          // Clicks in the hub gap count as hub (back), never as dismiss.
          if (Math.sqrt(dx * dx + dy * dy) < root.hubRadius + root.wedgeGap) root.goBack()
          else root.cancel()
        }
      }

      // Wedge icons positioned at each sector's mid-angle. Icon only —
      // the focused wedge's text is shown in the hub instead.
      Repeater {
        id: wedges
        model: root.currentRows
        Item {
          id: wedgeItem
          required property var modelData
          required property int index
          readonly property bool hovered: index === root.hoveredIndex
          readonly property bool pressed: index === root.pressedIndex
          readonly property bool dimmed: root.filterText.trim() && wedgeItem.modelData && root.ringMatchMap[wedgeItem.modelData.id] !== true
          readonly property bool imageIcon: wedgeItem.modelData
            && (wedgeItem.modelData.kind === "app" || root.isImageIcon(wedgeItem.modelData.icon))
          // centerDeg already includes the -90 top offset; convert to rad directly.
          readonly property real rad: root.centerDeg(index) * Math.PI / 180
          x: wheelHolder.width / 2 + Math.cos(rad) * root.iconRingR - width / 2
          y: wheelHolder.height / 2 + Math.sin(rad) * root.iconRingR - height / 2
          width: root.iconBox
          height: root.iconBox
          transformOrigin: Item.Center
          scale: wedgeItem.pressed ? 0.82 : 1
          Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutQuad } }

          // Image icon (app icons + custom image paths) or glyph icon.
          // Both share one box: images fill it via PreserveAspectFit,
          // glyphs ink it via the measured per-glyph size below.
          readonly property int pictBox: Math.round(root.iconBox * 0.62)
          readonly property string pictSrc: {
            if (!wedgeItem.modelData) return ""
            if (wedgeItem.modelData.kind === "app") return root.iconSourceFor(wedgeItem.modelData.appIcon)
            return root.iconSourceFor(wedgeItem.modelData.icon)
          }
          Image {
            visible: wedgeItem.imageIcon
            anchors.centerIn: parent
            width: wedgeItem.pictBox
            height: wedgeItem.pictBox
            opacity: wedgeItem.dimmed ? 0.25 : 1
            fillMode: Image.PreserveAspectFit
            // SVGs rasterize at 512 (see root.svgSource); anything else
            // loads at display size.
            sourceSize.width: root.svgSource(wedgeItem.pictSrc) ? 512 : width * Screen.devicePixelRatio
            sourceSize.height: root.svgSource(wedgeItem.pictSrc) ? 512 : height * Screen.devicePixelRatio
            source: wedgeItem.pictSrc
            asynchronous: true
          }
          Text {
            visible: !wedgeItem.imageIcon
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.glyphFor(wedgeItem.modelData)
            color: wedgeItem.pressed ? root.contentOn(root.accent) : (wedgeItem.hovered ? root.contentOn(root.selectionFill) : root.foreground)
            opacity: wedgeItem.dimmed && !wedgeItem.hovered ? 0.25 : 1
            font.family: root.glyphFontFor(wedgeItem.modelData) || Style.fontFamily
            font.pixelSize: root.glyphPixelSizeFor(wedgeItem.modelData, wedgeItem.pictBox)
          }
        }
      }
      } // ringContent

      // Hub: back affordance + keyboard focus.
      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        z: root.confirmOpen ? 20 : 0

        ConfirmDialog {
          id: confirmDialog
          anchors.fill: parent
          opened: root.confirmOpen
          z: 10
          message: root.confirmTarget ? ("Do you want to " + (root.confirmTarget.label || "confirm") + "?") : "Confirm?"
          confirmText: "Confirm"
          background: root.background
          foreground: root.foreground
          scrim: root.scrim
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: Style.fontFamily
          cornerRadius: root.cornerRadius
          onCanceled: root.cancelConfirm()
          onConfirmed: root.confirmDestructive()
        }
        Keys.onPressed: function(event) {
          if (root.confirmOpen) {
            if (confirmDialog.handleKey(event)) event.accepted = true
            return
          }
          // Editor mode: fields own the keyboard; Esc alone backs out.
          if (root.editorOpen) {
            if (event.key === Qt.Key_Escape) { root.editorBack(); event.accepted = true }
            return
          }

          var n = root.currentRows.length
          if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else if (root.activeMenu === "root") root.cancel()
            else root.goBack()
            event.accepted = true
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
            event.accepted = true
          } else if (event.key === Qt.Key_Backspace) {
            root.goBack()
            event.accepted = true
          } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Up) {
            root.stepHover(-1)
            event.accepted = true
          } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
            root.stepHover(1)
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            if (root.filterText.trim()) {
              var hov = root.hoveredEntry()
              if (hov && root.isRingMatch(hov)) root.activateEntry(hov)
              else if (root.bestGlobal) root.activateEntry(root.bestGlobal)
            } else if (root.hoveredIndex >= 0) root.activateIndex(root.hoveredIndex)
            else if (n > 0) { root.hoveredIndex = 0 }
            event.accepted = true
          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127 && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.ShiftModifier)) {
            root.setFilter(root.filterText + event.text)
            event.accepted = true
          }
        }
      }

      Column {
        id: hubCol
        anchors.centerIn: parent
        width: root.hubRadius * 2 - Style.space(12)
        spacing: Style.space(2)
        // Hub content fades + settles with the ring, like island's Surface
        // content once the morph starts (slide exaggerated to read here).
        opacity: root.menuT
        // Logical px so the travel scales with the theme like all other
        // geometry (a raw constant would drift on denser/roomier themes).
        transform: Translate { y: (1 - root.menuT) * Style.space(16) }
        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: root.filterText.trim() ? (root.matchCount + (root.matchCount === 1 ? " match" : " matches")) : (root.hoveredEntry() ? root.activeTitle() : (root.activeMenu === "root" ? "Omarchy" : "‹ back"))
          color: root.foreground
          opacity: 0.55
          font.family: Style.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }
        // Focused wedge's icon above its name; hidden when the hub shows
        // only the menu itself.
        Item {
          anchors.horizontalCenter: parent.horizontalCenter
          width: Style.space(52)
          height: Style.space(52)
          visible: root.hubEntry() !== null
          Image {
            anchors.centerIn: parent
            width: Math.round(parent.width * 0.85)
            height: Math.round(parent.height * 0.85)
            visible: root.hubEntryIsImage()
            fillMode: Image.PreserveAspectFit
            sourceSize.width: root.svgSource(root.hubEntryIconSource()) ? 512 : width * Screen.devicePixelRatio
            sourceSize.height: root.svgSource(root.hubEntryIconSource()) ? 512 : height * Screen.devicePixelRatio
            source: root.hubEntryIconSource()
            asynchronous: true
          }
          Text {
            anchors.centerIn: parent
            visible: !root.hubEntryIsImage()
            textFormat: Text.PlainText
            text: root.hubEntry() ? root.glyphFor(root.hubEntry()) : ""
            color: (((root.filterText.trim() && root.bestGlobal) || root.hoveredEntry()) ? root.selectedText : root.foreground)
            font.family: root.glyphFontFor(root.hubEntry()) || Style.fontFamily
            font.pixelSize: root.glyphPixelSizeFor(root.hubEntry(), Math.round(Style.space(52) * 0.85))
          }
        }
        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: root.hubTitle()
          color: root.launchFlashing ? root.accent : (((root.filterText.trim() && root.bestGlobal) || root.hoveredEntry()) ? root.selectedText : root.foreground)
          font.family: Style.fontFamily
          font.pixelSize: Style.font.heading
          font.weight: Font.Medium
          elide: Text.ElideRight
          maximumLineCount: 2
          wrapMode: Text.Wrap
        }
        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          textFormat: Text.PlainText
          text: root.hubSub()
          color: root.foreground
          opacity: 0.65
          font.family: Style.fontFamily
          font.pixelSize: Style.font.bodySmall
          elide: Text.ElideRight
        }
      }
    }

    // Hint bar.
    Text {
      visible: !root.dmenuActive
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.gapsOut + Style.space(20)
      textFormat: Text.PlainText
      text: root.filterText.trim() ? "Enter launches best match • Esc clears filter" : "Click a wedge to open / run • hub to go back • type to filter • right-click for editor • Esc to close"
      color: root.foreground
      opacity: 0.5
      font.family: Style.fontFamily
      font.pixelSize: Style.font.bodySmall
    }

    // Empty state.
    Text {
      visible: !root.dmenuActive && root.currentRows.length === 0
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: "Nothing here yet"
      color: root.foreground
      opacity: 0.7
      font.family: Style.fontFamily
      font.pixelSize: Style.font.title
    }

    // ---- dmenu surface: select / input / keybindings ----
    // A plain themed list rather than the wheel. The wheel's own look is
    // untouched; this only appears for omarchy-menu-select/input/keybindings
    // payloads, which stock's dmenu helpers rely on.
    Item {
      id: dmenuLayer
      anchors.fill: parent
      visible: root.dmenuActive
      z: 30

      Item {
        id: dmenuKeyCatcher
        anchors.fill: parent
        Keys.onPressed: function(event) { root.handleDmenuKey(event) }
      }

      Rectangle {
        id: dmenuCard
        anchors.centerIn: parent
        width: Math.min(Style.space(root.dmenuWidth), parent.width - Style.gapsOut * 2)
        height: Math.min(root.dmenuCardHeight(), parent.height - Style.gapsOut * 2)
        radius: root.cornerRadius
        color: root.background
        border.width: 1
        border.color: root.border

        // Keep clicks on the card from reaching the dismiss scrim below.
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

        Column {
          anchors.fill: parent
          anchors.margins: Style.space(18)
          spacing: Style.space(8)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.dmenuPrompt
            color: root.foreground
            opacity: 0.7
            font.family: Style.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          Item {
            width: parent.width
            height: Style.space(36)

            Rectangle {
              anchors.fill: parent
              radius: Math.max(2, root.cornerRadius / 2)
              color: Util.alpha(root.foreground, 0.06)
            }

            FilterInput {
              id: dmenuFilterInput
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              anchors.rightMargin: Style.space(10)
              keyHandler: dmenuKeyCatcher
              color: root.foreground
              font.family: Style.fontFamily
              font.pixelSize: Style.font.heading
              onTextEdited: {
                root.dmenuQuery = text
                root.rebuildDmenuRows()
              }
            }

            Text {
              anchors.fill: parent
              anchors.leftMargin: Style.space(10)
              verticalAlignment: Text.AlignVCenter
              visible: !root.dmenuQuery && !dmenuFilterInput.preeditText
              textFormat: Text.PlainText
              text: root.mode === "input" ? "Type a value…" : "Type to filter…"
              color: root.foreground
              opacity: 0.4
              font.family: Style.fontFamily
              font.pixelSize: Style.font.heading
            }
          }

          ListView {
            id: dmenuList
            width: parent.width
            height: root.mode === "input" ? 0 : root.dmenuRowsHeight()
            visible: root.mode !== "input"
            clip: true
            model: root.dmenuRows
            boundsBehavior: Flickable.StopAtBounds
            currentIndex: root.dmenuIndex

            delegate: Rectangle {
              width: ListView.view.width
              height: root.dmenuRowHeight
              radius: Math.max(2, root.cornerRadius / 3)
              color: index === root.dmenuIndex ? root.selectionFill : "transparent"

              Text {
                anchors.left: parent.left
                anchors.leftMargin: Style.space(10)
                anchors.right: detailText.visible ? detailText.left : parent.right
                anchors.rightMargin: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: (modelData.icon ? modelData.icon + "  " : "") + modelData.label
                color: index === root.dmenuIndex ? root.contentOn(root.selectionFill) : root.foreground
                font.family: Style.fontFamily
                font.pixelSize: Style.font.body
                elide: Text.ElideRight
              }

              Text {
                id: detailText
                anchors.right: parent.right
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width * 0.45
                visible: !!modelData.detail
                textFormat: Text.PlainText
                text: modelData.detail || ""
                color: root.foreground
                opacity: index === root.dmenuIndex ? 0.8 : 0.5
                horizontalAlignment: Text.AlignRight
                elide: Text.ElideRight
                font.family: Style.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.dmenuIndex = index
                  root.activateDmenuRow(index)
                }
              }
            }
          }

          Text {
            width: parent.width
            visible: root.mode !== "input" && root.dmenuRows.length === 0
            textFormat: Text.PlainText
            text: root.mode === "keybindings" && !root.keybindingsLoaded
              ? "Loading keybindings…"
              : (root.dmenuQuery ? "No matches for “" + root.dmenuQuery + "”" : "Nothing here yet")
            color: root.foreground
            opacity: 0.65
            font.family: Style.fontFamily
            font.pixelSize: Style.font.body
            horizontalAlignment: Text.AlignHCenter
          }
        }
      }
    }

    // ---- wheel editor overlay (edits the user extension file only) ----
    Item {
      id: editorLayer
      anchors.fill: parent
      visible: root.editorOpen
      // Swallow every click so the scrim-cancel underneath never fires.
      MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        onClicked: {}
      }
      Rectangle {
        anchors.fill: parent
        color: Util.alpha(root.background, 0.55)
      }

      Rectangle {
        id: editorCard
        width: Math.min(Style.space(560), parent.width - Style.gapsOut * 2)
        height: Math.min(Style.space(620), parent.height - Style.gapsOut * 2 - Style.space(40))
        anchors.centerIn: parent
        color: root.background
        border.color: root.border
        border.width: Math.max(1, Style.space(1))
        radius: root.cornerRadius

        Column {
          id: editorCol
          anchors.fill: parent
          anchors.margins: Style.spacing.panelPadding
          spacing: Style.space(8)

          Item {
            id: editorHeader
            width: parent.width
            height: Math.max(editorTitle.height, editorClose.height)
            Text {
              id: editorTitle
              anchors.left: parent.left
              anchors.right: editorClose.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "Wheel editor"
              color: root.foreground
              font.family: Style.fontFamily
              font.pixelSize: Style.font.title
              font.weight: Font.Medium
              elide: Text.ElideRight
            }
            Button {
              id: editorClose
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: "Close"
              onClicked: root.closeEditor()
            }
          }

          Text {
            id: editorPathText
            width: parent.width
            textFormat: Text.PlainText
            text: root.editorMenu === "root" ? "Top level" : WheelModel.pathFor(root.items, root.editorMenu)
            color: root.foreground
            opacity: 0.6
            font.family: Style.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          // List mode: browse entries, drill, add.
          Item {
            id: editorListSlot
            width: parent.width
            height: root.editorFormOpen ? 0 : (parent.height - editorHeader.height - editorPathText.height - editorFooter.height - editorCol.spacing * 4)
            visible: !root.editorFormOpen
            clip: true
            Flickable {
              anchors.fill: parent
              clip: true
              contentHeight: editorListCol.height
              Column {
                id: editorListCol
                width: parent.width
                spacing: Style.space(4)
                Text {
                  width: parent.width
                  visible: root.editorRows().length === 0
                  textFormat: Text.PlainText
                  text: "No items here — add one."
                  color: root.foreground
                  opacity: 0.6
                  font.family: Style.fontFamily
                  font.pixelSize: Style.font.body
                }
                Repeater {
                  model: root.editorRows()
                  Item {
                    required property var modelData
                    width: editorListCol.width
                    height: Style.space(40)
                    // Tap a submenu row to drill in; buttons above consume
                    // their own clicks first.
                    MouseArea {
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: (modelData.kind === "menu" || modelData.kind === "link") ? Qt.PointingHandCursor : Qt.ArrowCursor
                      onClicked: {
                        var t = modelData.kind === "link" ? modelData.target : modelData.id
                        if ((modelData.kind === "menu" || modelData.kind === "link") && t) root.editorMenu = t
                      }
                    }
                    Row {
                      anchors.fill: parent
                      spacing: Style.space(8)
                    Text {
                      width: Style.space(28)
                      height: parent.height
                      verticalAlignment: Text.AlignVCenter
                      horizontalAlignment: Text.AlignHCenter
                      textFormat: Text.PlainText
                      text: root.isImageIcon(modelData.icon) ? "▦" : (modelData.icon || "•")
                      color: root.foreground
                      font.family: modelData.iconFont || Style.fontFamily
                      font.pixelSize: Style.font.title
                    }
                    Column {
                      width: parent.width - Style.space(28) - Style.space(64) - Style.space(72) - parent.spacing * 3
                      anchors.verticalCenter: parent.verticalCenter
                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: root.labelFor(modelData) + ((modelData.kind === "menu" || modelData.kind === "link") ? " ›" : "")
                        color: root.foreground
                        font.family: Style.fontFamily
                        font.pixelSize: Style.font.body
                        elide: Text.ElideRight
                      }
                      Text {
                        width: parent.width
                        textFormat: Text.PlainText
                        text: {
                          var badge = root.editorBadge(modelData)
                          return modelData.id + (badge ? " • " + badge : "")
                        }
                        color: root.foreground
                        opacity: 0.55
                        font.family: Style.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        elide: Text.ElideRight
                      }
                    }
                    Button {
                      width: Style.space(64)
                      anchors.verticalCenter: parent.verticalCenter
                      visible: modelData.id !== "recent" && root.editorBadge(modelData) !== "auto"
                      text: "Edit"
                      onClicked: root.beginEditorEdit(modelData.id)
                    }
                    Button {
                      width: Style.space(72)
                      anchors.verticalCenter: parent.verticalCenter
                      visible: modelData.id === "recent" ? root.recentEntries.length > 0 : root.editorBadge(modelData) !== "auto"
                      text: modelData.id === "recent" ? "Clear" : root.editorDelLabel(modelData)
                      onClicked: {
                        if (modelData.id === "recent") { root.clearRecent(); return }
                        var badge = root.editorBadge(modelData)
                        if (badge === "hidden") root.unhideEditorItem(modelData.id)
                        else root.deleteEditorItem(modelData.id)
                      }
                    }
                    }
                  }
                }
              }
            }
          }

          // Form mode: add / edit a single entry.
          Column {
            id: editorFormSlot
            width: parent.width
            visible: root.editorFormOpen
            height: root.editorFormOpen ? implicitHeight : 0
            spacing: Style.space(6)
            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: root.editorEditingId ? "Edit item" : "New item"
              color: root.foreground
              font.family: Style.fontFamily
              font.pixelSize: Style.font.subtitle
              font.weight: Font.Medium
            }
            TextField {
              id: editorLabelField
              width: parent.width
              placeholderText: "Label (required)"
              onAccepted: root.saveEditorForm()
              Keys.onEscapePressed: { root.editorBack(); event.accepted = true }
            }
            Row {
              width: parent.width
              spacing: Style.space(8)
              TextField {
                id: editorIconField
                width: parent.width - previewBox.width - parent.spacing
                placeholderText: "Icon glyph or image path"
                onAccepted: root.saveEditorForm()
                Keys.onEscapePressed: { root.editorBack(); event.accepted = true }
              }
              Item {
                id: previewBox
                width: Style.space(40)
                height: Style.space(40)
                Text {
                  visible: !root.isImageIcon(editorIconField.text)
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: editorIconField.text || "•"
                  color: root.foreground
                  font.family: Style.fontFamily
                  font.pixelSize: Style.font.display
                }
                Image {
                  visible: root.isImageIcon(editorIconField.text)
                  anchors.centerIn: parent
                  width: Style.space(32)
                  height: Style.space(32)
                  fillMode: Image.PreserveAspectFit
                  source: root.iconSourceFor(editorIconField.text)
                  asynchronous: true
                }
              }
            }
            Toggle {
              id: editorKindToggle
              width: parent.width
              visible: !root.editorLockKind
              label: "Run a command"
              description: "Off = submenu that holds more items"
              checked: root.editorIsActionForm
              onClicked: root.editorIsActionForm = !root.editorIsActionForm
            }
            TextField {
              id: editorCommandField
              width: parent.width
              visible: root.editorIsActionForm
              placeholderText: "Command (required for actions)"
              onAccepted: root.saveEditorForm()
              Keys.onEscapePressed: { root.editorBack(); event.accepted = true }
            }
            Text {
              width: parent.width
              visible: root.editorError !== ""
              textFormat: Text.PlainText
              text: root.editorError
              color: Commons.Color.urgent
              font.family: Style.fontFamily
              font.pixelSize: Style.font.bodySmall
              wrapMode: Text.Wrap
            }
            Row {
              width: parent.width
              spacing: Style.space(8)
              Button {
                text: "Save"
                onClicked: root.saveEditorForm()
              }
              Button {
                text: "Cancel"
                onClicked: {
                  root.editorFormOpen = false
                  root.editorError = ""
                  keyCatcher.forceActiveFocus()
                }
              }
            }
          }

          Item {
            id: editorFooter
            width: parent.width
            height: visible ? Style.space(36) : 0
            visible: !root.editorFormOpen
            Button {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              visible: root.editorMenu !== "root"
              text: "‹ Back"
              onClicked: root.editorBack()
            }
            Button {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.verticalCenter: parent.verticalCenter
              visible: root.editorMenu === "root"
              text: "Design: " + (root.wheelDesign === "witcher3" ? "Witcher 3" : "RDR2")
              onClicked: {
                var nextDesign = root.wheelDesign === "witcher3" ? "rdr2" : "witcher3"
                root.wheelDesign = nextDesign
                // Persist into user file settings
                var path = root.userMenuPath
                try {
                  // We can record or update user extension file
                  root.applyUserFileOps([{ t: "set-design", value: nextDesign }])
                } catch (e) {}
              }
            }
            Button {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: "+ Add item"
              onClicked: root.beginEditorAdd()
            }
          }
        }
      }
    }
  }
}
