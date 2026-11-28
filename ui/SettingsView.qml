import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Glyphs.js" as Glyphs

// Omarchy has no settings screen for plugin widgets, so the panel is it.
// The rooms' hero with a way back, then sections from the panel kit, as the
// other plugins lay out their settings, ending in About and updates. The
// kit's icons come out as pixel art through Glyph.qml.
Column {
  id: view

  required property var host
  readonly property var service: host.service
  readonly property var update: service ? service.update : ({})

  spacing: Style.space(12)

  readonly property string updateState: update.state || "unknown"

  // How long ago the last check was, in words.
  function ago(seconds) {
    var s = Number(seconds || 0)
    if (s <= 0) return ""
    var minutes = Math.floor((Date.now() / 1000 - s) / 60)
    if (minutes < 1) return "just now"
    if (minutes < 60) return minutes + " min ago"
    var hours = Math.floor(minutes / 60)
    return hours < 24 ? hours + " h ago" : Math.floor(hours / 24) + " d ago"
  }

  // The same words as the other plugins' About sections.
  readonly property string updateLine: {
    if (update.busy && update.applying) return "Updating…"
    if (update.busy) return "Checking…"
    if (updateState === "outdated") {
      var line = update.version && update.version !== service.version
        ? "Version " + update.version + " is available" : "An update is available"
      return update.modified ? line + ". Your edits in the plugin folder are set aside first." : line
    }
    if (updateState === "current") return "Up to date · checked " + ago(update.checked)
    if (updateState === "offline") return "Couldn't reach GitHub"
    if (updateState === "failed") return update.message || "The update didn't go through"
    if (updateState === "unmanaged") return "Installed without git, so it can't update itself"
    return "Not checked yet"
  }

  HeroBlock {
    id: hero
    width: parent.width
    host: view.host
    logo: true
    muted: !!(view.service && view.service.masterMuted)
    title: "Settings"
    line: "Changes save as you make them"

    PixelButton {
      icon: "arrow-left"
      nudge: Math.round(view.host.gearTurn * 2)
      tooltipText: "Back to the mixer (esc)"
      foreground: view.host.fg
      fontFamily: view.host.fontFamily
      onClicked: view.host.setView("mixer")
    }
  }

  PanelSeparator { foreground: view.host.fg }

  SectionHeader {
    icon: Glyphs.cog
    title: "GENERAL"
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
  }

  SwitchRow {
    icon: Glyphs.sliders
    label: "Virtual channels"
    hint: "Game, Chat, Media and Aux, mixed per output"
    checked: view.service ? view.service.manageGraph : true
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onToggled: view.service.setManageGraph(!view.service.manageGraph)
  }

  Notice {
    visible: !!view.service && view.service.legacy
    tone: "urgent"
    icon: Glyphs.alert
    text: view.host.legacyLine
    actionLabel: "Switch"
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onActioned: view.service.takeOver()
  }

  // With reduced motion the spectrum stays off whatever the switch says,
  // so the switch shows it off and cannot be turned.
  SwitchRow {
    icon: Glyphs.music
    label: "Visualizer"
    hint: Style.reduceMotion ? "Off while reduced motion is on" : "A spectrum of what's playing, behind the title. Off with reduced motion."
    checked: !Style.reduceMotion && (view.service ? view.service.visualizer : true)
    interactive: !Style.reduceMotion
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onToggled: view.service.setVisualizer(!view.service.visualizer)
  }

  // cava comes from Arch's repos. Sonus asks to install it on its own only
  // right after an update that said so; otherwise this button asks. A closed
  // password prompt or a failed pacman lands here.
  Notice {
    visible: !!view.service && view.service.visualizer && !Style.reduceMotion && view.service.engineUp && !view.service.cavaInstalled
    tone: view.service && view.service.cavaMessage !== "" ? "urgent" : "accent"
    icon: Glyphs.download
    busy: !!view.service && view.service.cavaInstalling
    text: {
      var sv = view.service
      if (!sv) return ""
      if (sv.cavaInstalling) return "Installing cava…"
      if (sv.cavaMessage !== "" && sv.cavaMessageFinal) return sv.cavaMessage + "."
      return (sv.cavaMessage !== "" ? sv.cavaMessage + ". " : "") + "Install cava to see the visualizer."
    }
    actionLabel: "Install"
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onActioned: view.service.installCava()
  }

  // Sonus rewrites EasyEffects' own settings for this, so it waits to be
  // asked, and only shows where EasyEffects is installed.
  SwitchRow {
    visible: !!view.service && view.service.easyeffectsInstalled
    icon: Glyphs.sliders
    label: "Manage EasyEffects"
    hint: "Stops it pulling apps out of their channels and EQ-ing the mix twice. Changes EasyEffects' settings."
    checked: !!view.service && view.service.easyeffects
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onToggled: view.service.setEasyeffects(!view.service.easyeffects)
  }

  PanelSeparator { foreground: view.host.fg }

  SectionHeader {
    icon: Glyphs.palette
    title: "COLOURS"
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
  }

  Column {
    width: parent.width
    spacing: Style.space(6)

    Seg {
      options: [
        { value: "rooms", label: "Rooms", hint: "Each room in its own colour from the theme" },
        { value: "theme", label: "Theme", hint: "Every room in the theme's accent, like Omarchy's panels" }
      ]
      value: view.service ? view.service.colors : "rooms"
      foreground: view.host.fg
      fontFamily: view.host.fontFamily
      onPicked: function(value) { view.service.setColors(value) }
    }

    Caption {
      width: parent.width
      foreground: view.host.fg
      fontFamily: view.host.fontFamily
      text: view.service && view.service.colors === "theme"
        ? "Every room takes the theme's accent colour."
        : "Devices blue, Game green, Chat cyan, Media magenta, Aux yellow, from the theme's palette."
    }
  }

  PanelSeparator { foreground: view.host.fg }

  SectionHeader {
    icon: Glyphs.keyboard
    title: "SHORTCUT"
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
  }

  // The bind lives in the person's own Hyprland config, so it is there
  // only while this is on.
  SwitchRow {
    icon: Glyphs.keyboard
    label: "Ctrl+Alt+V opens Sonus"
    hint: view.service && view.service.shortcut === true && view.service.shortcutStatus !== "installed"
      ? "Writing the bind…"
      : "Adds the bind to ~/.config/hypr/bindings.lua, in place of anything else on those keys"
    checked: !!view.service && view.service.shortcut === true
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onToggled: view.service.setShortcut(view.service.shortcut !== true)
  }

  PanelSeparator { foreground: view.host.fg }

  UpdateSection {
    icon: Glyphs.update
    name: "Sonus"
    version: view.service ? view.service.version : ""
    line: view.updateLine
    available: view.updateState === "outdated" && !view.update.busy
    checking: !!view.update.busy && !view.update.applying
    busy: !!view.update.busy
    managed: view.updateState !== "unmanaged"
    notes: view.updateState === "outdated" && view.update.summary ? [view.update.summary] : []
    foreground: view.host.fg
    fontFamily: view.host.fontFamily
    onCheckRequested: view.service.checkUpdate(0)
    onApplyRequested: view.service.applyUpdate()
  }
}
