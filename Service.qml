import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import "ui/Eq.js" as Eq
import "ui/Glyphs.js" as Glyphs
import "ui/Model.js" as Model
import "ui/Shortcut.js" as Shortcut

// The plugin's always-on half. It runs the engine (bin/sonus-engine), which
// owns the virtual channels and keeps every app routed whether the panel is
// open or not, and mirrors the engine's state for the panel in the bar.
//
// The panel itself is the bar widget (Panel.qml), one per monitor; they all
// read this one service, so there is one engine and one poller however many
// bars there are. `omarchy-shell sonus toggle` goes through the shell, which
// opens the panel on the focused monitor.
Scope {
  id: root

  property string omarchyPath: ""
  property var shell: null
  property var manifest: null

  readonly property string pluginId: "io.github.t3lluz.sonus"
  readonly property string version: manifest && manifest.version ? String(manifest.version) : "1.0.0"

  // From this file's URL rather than the manifest: the shell strips
  // __sourceDir from third-party manifests.
  readonly property string sourceDir: {
    var url = String(Qt.resolvedUrl("."))
    if (url.indexOf("file://") !== 0) return ""
    try { url = decodeURIComponent(url.substring(7)) } catch (e) { return "" }
    return url.replace(/\/$/, "")
  }

  // ---- engine state ---------------------------------------------------------

  property bool engineUp: false
  property bool configLoaded: false
  property var channels: ({})
  property ListModel appsModel: ListModel {}
  property var appInfo: ({})
  property int appsVersion: 0
  property string mixTarget: ""
  property bool ready: false
  property bool legacy: false
  property bool effectsRunning: false
  property string status: ""
  property var routes: ({})
  property var eqs: ({})
  property bool manageGraph: true
  property string noticeText: ""
  property bool noticeError: false
  // The device a notice is about, so its banner wears that device's icon.
  property string noticeForm: ""
  property double noticeAt: 0
  property var outputs: []
  property var inputs: []
  property string outputForm: "speaker"
  property string outputLabel: ""
  property string activeProfile: ""
  property int profileEpoch: 0
  // The next config line belongs to a device switch, so the open EQ reloads.
  property bool reloadEq: false
  // The engine's last word on updates: state is unknown | unmanaged |
  // current | outdated | offline | failed; checked is epoch seconds.
  property var update: ({ state: "unknown", local: "", busy: false, applying: false,
    version: "", summary: "", behind: 0, modified: false, message: "", checked: 0 })
  readonly property bool updateAvailable: update.state === "outdated" && !update.busy
  // Optimistic assignments, shown until a snapshot confirms them.
  property var pendingRoutes: ({})

  readonly property var master: channels.master || null
  readonly property real masterVolume: master ? overridden("vol", "master", master.volume) : 0
  readonly property bool masterMuted: master ? overridden("mute", "master", master.muted) : false

  function send(message) {
    if (engine.running) engine.write(JSON.stringify(message) + "\n")
  }

  // ---- icons ------------------------------------------------------------------

  property var iconCache: ({})

  function resolveIcon(app) {
    var names = [app.icon_name, app.binary, String(app.name || "").toLowerCase(),
      String(app.name || "").toLowerCase().replace(/\s+/g, "-")]
    for (var i = 0; i < names.length; i++) {
      if (!names[i]) continue
      var path = Quickshell.iconPath(names[i], true)
      if (path) return path
    }
    // Electron apps often report a binary ("zen-bin") no icon theme knows;
    // their desktop entry does.
    for (var j = 0; j < names.length; j++) {
      if (!names[j]) continue
      try {
        var entry = DesktopEntries.heuristicLookup(names[j])
        if (entry && entry.icon) {
          var found = Quickshell.iconPath(entry.icon, true)
          if (found) return found
        }
      } catch (e) {}
    }
    return Quickshell.iconPath("audio-x-generic", true) || ""
  }

  function iconFor(app) {
    if (iconCache[app.key] !== undefined) return iconCache[app.key]
    var path = resolveIcon(app)
    iconCache[app.key] = path
    return path
  }

  // ---- snapshots ----------------------------------------------------------------

  function indexOfApp(key) {
    for (var i = 0; i < appsModel.count; i++) if (appsModel.get(i).key === key) return i
    return -1
  }

  // Updates the model in place so strips keep their identity: a strip being
  // dragged or animated must not be rebuilt under the pointer.
  function syncApps(list) {
    var info = {}
    for (var i = 0; i < list.length; i++) info[list[i].key] = list[i]
    for (var r = appsModel.count - 1; r >= 0; r--)
      if (!info[appsModel.get(r).key]) appsModel.remove(r)
    for (var j = 0; j < list.length; j++) {
      var a = list[j]
      var row = {
        key: a.key, name: a.name, binary: a.binary, volume: a.volume,
        muted: a.muted, channel: a.channel, icon: iconFor(a)
      }
      var idx = indexOfApp(a.key)
      if (idx < 0) {
        appsModel.insert(j, row)
        continue
      }
      if (idx !== j) appsModel.move(idx, j, 1)
      var cur = appsModel.get(j)
      for (var field in row) if (cur[field] !== row[field]) appsModel.setProperty(j, field, row[field])
    }
    appInfo = info
    appsVersion++
  }

  function prunePending() {
    var now = Date.now()
    var next = {}
    var changed = false
    for (var key in pendingRoutes) {
      var p = pendingRoutes[key]
      var app = appInfo[key]
      if (!app || app.channel === p.channel || now - p.at > 6000) changed = true
      else next[key] = p
    }
    if (changed) pendingRoutes = next
  }

  function effectiveChannel(key, snapChannel) {
    var p = pendingRoutes[key]
    return p ? p.channel : (snapChannel || "")
  }

  function handleLine(line) {
    var msg
    try { msg = JSON.parse(line) } catch (e) { return }
    if (!msg || typeof msg !== "object") return
    if (msg.type === "state") {
      channels = msg.channels || {}
      syncApps(msg.apps || [])
      prunePending()
      mixTarget = msg.mixTarget || ""
      ready = msg.ready === true
      legacy = msg.legacy === true
      effectsRunning = msg.effectsRunning === true
      status = msg.status || ""
      outputs = msg.outputs || []
      inputs = msg.inputs || []
      outputForm = msg.outputForm || "speaker"
      outputLabel = msg.outputLabel || ""
      if (msg.activeProfile) activeProfile = msg.activeProfile
      if (msg.profileEpoch) profileEpoch = msg.profileEpoch
      engineUp = true
    } else if (msg.type === "profile") {
      activeProfile = msg.key || activeProfile
      profileEpoch = msg.epoch || profileEpoch
      reloadEq = true
      var applied = {}
      applied["vol:master"] = { value: msg.masterVolume, at: Date.now() }
      applied["mute:master"] = { value: !!msg.masterMuted, at: Date.now() }
      var mixes = msg.channels || {}
      for (var name in mixes) {
        applied["vol:" + name] = { value: mixes[name].volume, at: Date.now() }
        applied["mute:" + name] = { value: !!mixes[name].muted, at: Date.now() }
      }
      overrides = applied
      overrideTimer.restart()
    } else if (msg.type === "config") {
      routes = msg.routes || {}
      var next = {}
      var stored = msg.eq || {}
      for (var k in stored) next[k] = Eq.normalized(stored[k])
      eqs = next
      manageGraph = msg.manageGraph !== false
      visualizer = msg.visualizer !== false
      colors = msg.colors === "theme" ? "theme" : "rooms"
      shortcut = msg.shortcut === true ? true : msg.shortcut === false ? false : null
      easyeffects = msg.easyeffects === true
      easyeffectsInstalled = msg.easyeffectsInstalled === true
      configLoaded = true
      ensureShortcut()
    } else if (msg.type === "cava") {
      cavaInstalled = msg.installed === true
      cavaInstalling = msg.installing === true
      cavaMessage = msg.message || ""
      cavaMessageFinal = msg.final === true
    } else if (msg.type === "update") {
      var u = {}
      for (var a in update) u[a] = update[a]
      for (var b in msg) if (b !== "type") u[b] = msg[b]
      if (msg.busy === false) u.applying = false
      update = u
    } else if (msg.type === "notice") {
      noticeText = msg.text || ""
      noticeError = msg.error === true
      noticeForm = msg.form || ""
      noticeAt = Date.now()
      noticeTimer.interval = noticeError ? 9000 : 5000
      // A notice from while the panel was shut waits to be seen.
      if (opened) noticeTimer.restart()
    } else if (msg.type === "output") {
      outputForm = msg.form || outputForm
      outputLabel = msg.label || outputLabel
      announceOutput(msg.label || "", msg.form || "")
    }
  }

  // The device toast: Omarchy's own OSD, with the device's icon and name, so
  // a switch from a keybinding, a cable or Bluetooth reads at a glance. An
  // open panel shows the switch itself, so it gets no toast on top.
  function announceOutput(label, form) {
    if (opened || label === "" || !shell || typeof shell.summon !== "function") return
    shell.summon("omarchy.osd", JSON.stringify({
      icon: Glyphs.deviceGlyph(form),
      message: label,
      duration: 2000
    }))
  }

  // Look again the moment the system output changes, so the toast and the
  // device's mix follow a switch at once rather than at the next idle poll.
  Connections {
    target: Pipewire
    function onDefaultAudioSinkChanged() { root.send({ cmd: "refresh" }) }
  }

  Timer {
    id: noticeTimer
    interval: 5000
    onTriggered: root.noticeText = ""
  }

  function dismissNotice() {
    noticeTimer.stop()
    noticeText = ""
    noticeForm = ""
  }

  // ---- commands ---------------------------------------------------------------

  function idsFor(key) {
    if (channels[key]) return [channels[key].node_id]
    var app = appInfo[key]
    return app ? (app.members && app.members.length ? app.members : [app.node_id]) : []
  }

  // What was just set wins over snapshots for a moment: a poll taken before
  // the write landed still carries the old value, and showing it would
  // bounce the slider back.
  property var overrides: ({})

  function override(field, key, value) {
    var next = {}
    for (var k in overrides) next[k] = overrides[k]
    next[field + ":" + key] = { value: value, at: Date.now() }
    overrides = next
    overrideTimer.restart()
  }

  function overridden(field, key, fallback) {
    var o = overrides[field + ":" + key]
    return o && Date.now() - o.at < 1600 ? o.value : fallback
  }

  Timer {
    id: overrideTimer
    interval: 1700
    onTriggered: root.overrides = ({})
  }

  function volumeOf(key) {
    var node = channels[key] || appInfo[key]
    return overridden("vol", key, node ? node.volume : 0)
  }

  function mutedOf(key) {
    var node = channels[key] || appInfo[key]
    return overridden("mute", key, node ? node.muted : false)
  }

  function setVolume(key, value) {
    var ids = idsFor(key)
    value = Math.max(0, Math.min(1, value))
    override("vol", key, value)
    if (ids.length) send({ cmd: "volume", ids: ids, value: value })
  }

  function setMute(key, value) {
    var ids = idsFor(key)
    override("mute", key, !!value)
    if (ids.length) send({ cmd: "mute", ids: ids, value: !!value })
  }

  // The wheel and the keys step on the meter's 5% grid, so a level set by
  // hand at 37% lands on 40 or 35, not 42.
  function adjustVolume(key, delta) {
    if (mutedOf(key) && delta > 0) setMute(key, false)
    setVolume(key, Math.max(0, Math.min(1, Math.round((volumeOf(key) + delta) * 20) / 20)))
  }

  function route(key, channel) {
    var next = {}
    for (var k in pendingRoutes) next[k] = pendingRoutes[k]
    next[key] = { channel: channel, at: Date.now() }
    pendingRoutes = next
    send({ cmd: "route", key: key, channel: channel })
  }

  function setEq(key, state) {
    var next = {}
    for (var k in eqs) next[k] = eqs[k]
    next[key] = state
    eqs = next
    send({ cmd: "eq", key: key, state: state })
  }

  function persist() { send({ cmd: "persist" }) }

  function setManageGraph(value) {
    manageGraph = value
    send({ cmd: "setting", key: "manage_graph", value: value })
  }

  function takeOver() { send({ cmd: "takeover" }) }

  function setVisualizer(value) {
    visualizer = value
    send({ cmd: "setting", key: "visualizer", value: value })
  }

  // "rooms": each room in a colour of its own. "theme": every room in the
  // theme's accent, like Omarchy's own panels.
  property string colors: "rooms"

  function setColors(value) {
    colors = value === "theme" ? "theme" : "rooms"
    send({ cmd: "setting", key: "colors", value: colors })
  }

  // Sonus changes EasyEffects' settings only once this is on.
  property bool easyeffects: false
  property bool easyeffectsInstalled: false

  function setEasyeffects(value) {
    easyeffects = value
    send({ cmd: "setting", key: "easyeffects", value: value })
  }

  function installCava() {
    if (cavaInstalling) return
    cavaInstalling = true
    cavaMessage = ""
    send({ cmd: "installCava" })
  }

  function selectOutput(id, name) { send({ cmd: "selectOutput", id: id, name: name }) }

  function selectInput(id, name) { send({ cmd: "selectInput", id: id, name: name }) }

  // The engine also checks on its own every few hours. This asks again only
  // when the last answer is older than `minutes`; 0 always asks.
  function checkUpdate(minutes) {
    if (update.busy || update.state === "unmanaged") return
    var checked = Number(update.checked || 0) * 1000
    if (minutes > 0 && checked > 0 && Date.now() - checked < minutes * 60000) return
    send({ cmd: "updateCheck" })
  }

  function applyUpdate() {
    if (update.busy || update.state !== "outdated") return
    var u = {}
    for (var k in update) u[k] = update[k]
    u.busy = true
    u.applying = true
    u.message = ""
    update = u
    send({ cmd: "updateApply" })
  }

  function nudgeMaster(steps) {
    if (master) adjustVolume("master", steps * 0.05)
  }

  function toggleMasterMute() {
    if (master) setMute("master", !mutedOf("master"))
  }

  function appsIn(channel) {
    var out = []
    for (var i = 0; i < appsModel.count; i++) {
      var row = appsModel.get(i)
      if (effectiveChannel(row.key, row.channel) === channel) out.push({ key: row.key, name: row.name, icon: row.icon, binary: row.binary })
    }
    return out
  }

  // ---- Ctrl+Alt+V -------------------------------------------------------------
  // Hyprland keeps an older bind for the same keys unless you unbind first, so
  // the marked block always unbinds before it binds. The bind goes into the
  // person's own bindings.lua, so it is there only while the Settings switch
  // is on. It starts off, except where an older Sonus already wrote the
  // block: that machine keeps it.

  readonly property string bindingsPath: {
    var home = Quickshell.env("HOME") || ""
    return home ? home + "/.config/hypr/bindings.lua" : ""
  }
  property string bindingsText: ""
  property bool bindingsKnown: false
  property string shortcutStatus: "missing"
  // true, false, or null before the first choice.
  property var shortcut: null

  function setShortcut(value) {
    shortcut = value
    send({ cmd: "setting", key: "shortcut", value: value })
    ensureShortcut()
  }

  function ensureShortcut() {
    if (!bindingsKnown || !bindingsPath || !configLoaded) return
    if (shortcut === null) {
      setShortcut(Shortcut.find(bindingsText) !== null)
      return
    }
    var next = shortcut ? Shortcut.apply(bindingsText) : Shortcut.remove(bindingsText)
    shortcutStatus = Shortcut.status(next)
    if (next === bindingsText) return
    bindingsText = next
    bindingsFile.setText(next)
    Quickshell.execDetached(["hyprctl", "reload"])
  }

  FileView {
    id: bindingsFile
    path: root.bindingsPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: {
      root.bindingsText = text()
      root.bindingsKnown = true
      root.ensureShortcut()
    }
    onLoadFailed: function(error) {
      // No file yet: the switch can still write one.
      root.bindingsText = ""
      root.bindingsKnown = error === FileViewError.FileNotFound
      if (root.bindingsKnown) root.ensureShortcut()
    }
    onFileChanged: reload()
  }

  // ---- the spectrum ----------------------------------------------------------
  // cava draws the title room's spectrum. It runs only while a panel shows
  // the mixer, with as many bars and steps as that panel's room fits, and
  // listens to the default output's monitor, so it hears every channel after
  // the mix. The engine installs cava (engine/sonus/cava.py) and says here
  // whether it is there.

  property bool visualizer: true
  property bool cavaInstalled: false
  property bool cavaInstalling: false
  property string cavaMessage: ""
  // The message is the whole story (pacman failed): nothing to add.
  property bool cavaMessageFinal: false
  // Set by the panel that is open: the grid its title room fits.
  property int spectrumBars: 0
  property int spectrumRows: 0
  // Something is coming out of an app; with nothing playing, cava rests.
  readonly property bool anyPlaying: {
    appsVersion
    for (var key in appInfo) if (appInfo[key] && appInfo[key].playing) return true
    return false
  }
  // A panel shows the mixer (it sets spectrumBars to 0 on its other pages).
  readonly property bool spectrumWanted: opened && anyPlaying
  // One level a bar, 0..spectrumRows.
  property var spectrum: []

  readonly property bool spectrumOn: spectrumWanted && visualizer && cavaInstalled
    && !Style.reduceMotion && spectrumBars > 1 && spectrumRows > 0

  // cava reads its config from a pipe, so nothing is written anywhere. 30
  // frames a second and a light smoothing (cava's default is 77) keep it on
  // the beat at half the cost of 60: bands jump up with the sound and fall
  // back a little softer.
  // 15 Hz to 15 kHz covers what music uses, from the lowest bass to the top
  // of the cymbals.
  readonly property string cavaConfig: [
    "[general]",
    "bars = " + spectrumBars,
    "autosens = 0",
    "sensitivity = " + Model.SPECTRUM.SENSITIVITY,
    "framerate = " + Model.SPECTRUM.FPS,
    "lower_cutoff_freq = 15",
    "higher_cutoff_freq = 15000",
    "[input]",
    "method = pipewire",
    "source = auto",
    "[output]",
    "method = raw",
    "channels = mono",
    "mono_option = average",
    "raw_target = /dev/stdout",
    "data_format = ascii",
    "ascii_max_range = " + Model.SPECTRUM.RANGE,
    "bar_delimiter = 59",
    "frame_delimiter = 10",
    "[smoothing]",
    "noise_reduction = 50",
    ""
  ].join("\n")

  // Scaled to the music's own level (Model.spectrumFrame), so a quiet song
  // fills the room as a loud one does.
  property real spectrumCeiling: 0

  function takeFrame(line) {
    var frame = Model.spectrumFrame(line, spectrumBars, spectrumRows, spectrumCeiling)
    spectrumCeiling = frame.ceiling
    var next = frame.levels
    var same = spectrum.length === next.length
    for (var i = 0; same && i < next.length; i++) if (spectrum[i] !== next[i]) same = false
    // Silence is the same frame over and over; nothing needs to redraw.
    if (!same) spectrum = next
  }

  // A new size needs a new cava: off for a moment, then on with the new
  // config.
  property bool cavaPause: false
  onCavaConfigChanged: if (cava.running) { cavaPause = true; cavaPauseTimer.restart() }

  Timer {
    id: cavaPauseTimer
    interval: 120
    onTriggered: root.cavaPause = false
  }

  Process {
    id: cava
    command: ["bash", "-c", "exec cava -p <(printf '%s' \"$1\")", "sonus-cava", root.cavaConfig]
    running: root.spectrumOn && !root.cavaPause
    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) { if (root) root.takeFrame(line) }
    }
    stderr: SplitParser {
      splitMarker: "\n"
      onRead: function(line) { if (line.trim() !== "") console.warn("sonus: cava: " + line) }
    }
    onRunningChanged: if (!running) { root.spectrum = []; root.spectrumCeiling = 0 }
    // cava ended on its own while it was still wanted (PipeWire restarted, a
    // crash): pause and start it again in a couple of seconds.
    onExited: function(code, status) {
      if (!root.spectrumOn || root.cavaPause) return
      console.warn("sonus: cava exited (" + code + "), starting it again")
      root.cavaPause = true
      cavaRetry.restart()
    }
  }

  Timer {
    id: cavaRetry
    interval: 2000
    onTriggered: root.cavaPause = false
  }

  // ---- the engine process -----------------------------------------------------

  Process {
    id: engine
    command: ["python3", "-I", root.sourceDir + "/bin/sonus-engine",
      "--plugin-dir", root.sourceDir, "--plugin-id", root.pluginId]
    running: root.sourceDir !== ""
    stdinEnabled: true
    stdout: SplitParser {
      splitMarker: "\n"
      // The engine can still be talking while a reload tears this down.
      onRead: function(line) { if (root) root.handleLine(line) }
    }
    stderr: SplitParser {
      splitMarker: "\n"
      onRead: function(line) { console.warn("sonus-engine: " + line) }
    }
    onRunningChanged: {
      if (running) {
        root.send({ cmd: "active", value: root.opened })
        root.send({ cmd: "look", slot: root.badgeSlot })
        return
      }
      root.engineUp = false
      restartTimer.start()
    }
  }

  // The engine draws its notifications' pictures (engine/sonus/notices.py)
  // for the slot the shell shows them in, Style.space(40), which follows
  // the theme's font size; it multiplies by the focused screen's scale.
  readonly property int badgeSlot: Style.space(40)
  onBadgeSlotChanged: send({ cmd: "look", slot: badgeSlot })

  // An engine that dies comes back, though not faster than every 3 s.
  Timer {
    id: restartTimer
    interval: 3000
    onTriggered: if (root.sourceDir !== "") engine.running = true
  }

  // ---- panel ------------------------------------------------------------------

  // Panels report in, so the engine polls fast only while one is showing.
  property int openPanels: 0
  readonly property bool opened: openPanels > 0
  onOpenedChanged: {
    send({ cmd: "active", value: opened })
    if (!opened || noticeText === "") return
    // Older than a few minutes is no longer news.
    if (Date.now() - noticeAt > 5 * 60000) dismissNotice()
    else noticeTimer.restart()
  }

  // A view to open on ("eq:chat", "settings"), set before the shell opens
  // the panel and taken by whichever panel opens.
  property string requestedView: ""

  function show() { if (shell && typeof shell.summon === "function") shell.summon(pluginId, "{}") }
  function hide() { if (shell && typeof shell.hide === "function") shell.hide(pluginId) }
  function toggle() { if (shell && typeof shell.toggle === "function") shell.toggle(pluginId, "{}") }
  function showView(view) {
    requestedView = view
    if (opened) requestedViewChanged()
    else show()
  }

  IpcHandler {
    target: "sonus"
    function toggle(): void { root.toggle() }
    function show(): void { root.show() }
    function hide(): void { root.hide() }
    function open(): void { root.show() }
    function close(): void { root.hide() }
    function eq(category: string): void { root.showView("eq:" + category) }
    function settings(): void { root.showView("settings") }
    // Sonus's notifications on made-up values: an update fails, and six
    // seconds later a retry goes through on the same card.
    function previewNotices(): string {
      root.send({ cmd: "previewNotices" })
      return "sending"
    }
    // The panel's Switch: stop the Sonus desktop app and its autostart.
    // Also useful when the app is not running but would start at login.
    function takeover(): string {
      root.takeOver()
      return "switching"
    }
    // Install a waiting update, or look for one.
    function update(): string {
      if (root.update.state === "outdated") {
        root.applyUpdate()
        return "updating to " + (root.update.version || "the latest commit")
      }
      root.checkUpdate(0)
      return "checking"
    }
    function status(): string {
      return JSON.stringify({
        engine: root.engineUp,
        opened: root.opened,
        panels: root.openPanels,
        status: root.status,
        legacy: root.legacy,
        master: root.master ? Math.round(root.masterVolume * 100) : null,
        output: root.outputLabel,
        outputForm: root.outputForm,
        profile: root.activeProfile,
        apps: root.appsModel.count,
        mixTarget: root.mixTarget,
        version: root.version,
        update: root.update.state,
        updateVersion: root.update.version || null,
        visualizer: {
          enabled: root.visualizer,
          cava: root.cavaInstalled,
          installing: root.cavaInstalling,
          running: cava.running,
          bars: root.spectrumBars,
          rows: root.spectrumRows,
          message: root.cavaMessage || null
        }
      })
    }
  }
}
