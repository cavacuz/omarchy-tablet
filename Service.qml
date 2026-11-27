import QtQuick
import Quickshell.Io

Item {
  id: root

  // Injected by omarchy-shell (service loader).
  property var shell: null
  property var manifest: null

  property bool deployed: false

  // The plugin root (same directory as this Service.qml). The shell strips
  // sourceDir from public manifests, so resolve from our own location.
  readonly property string pluginDir: {
    var u = Qt.resolvedUrl(".").toString()
    if (u.indexOf("file://") === 0) u = u.substring(7)
    return u
  }

  function run(cmd) {
    runner.command = ["bash", "-lc", cmd]
    runner.running = true
  }

  function deployCmd() {
    // File install + service enable. Runs once per plugin version: the
    // marker holds the manifest version that was deployed, so an
    // `omarchy plugin update` to a new version redeploys the installed
    // scripts/units once (a bare marker left updated users on stale
    // copies). Otherwise never touches anything after the stack is up.
    // The marker alone is not trusted: if the installed scripts are gone
    // (tablet-companion-uninstall from 0.3.6 or older left the marker
    // behind), deploy again. The first deploy sends one notification
    // saying what was set up and how to remove it.
    return 'set -e; ' +
      'M="$HOME/.local/state/omarchy-tablet/deployed"; ' +
      'S="$HOME/.config/hypr/scripts/tablet-services.sh"; ' +
      'V=$(sed -n \'s/.*"version"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p\' ' +
        JSON.stringify(pluginDir + "/manifest.json") + ' | head -n 1); ' +
      'FIRST=0; [[ -f $M ]] || FIRST=1; ' +
      'if [[ ! -f $M || ! -x $S || $(cat "$M") != "$V" ]]; then ' +
      '  /bin/bash ' + JSON.stringify(pluginDir + "/install.sh") + ' --no-sudo --quiet; ' +
      '  mkdir -p "$(dirname "$M")"; printf "%s" "$V" > "$M"; ' +
      '  if (( FIRST )); then ' +
      '    omarchy-notification-send -u normal "Tablet Companion is set up" ' +
      '"Added its block to hyprland.lua, bindings.lua and input.lua (backups kept) and enabled its user services. ' +
      'To remove it, run tablet-companion-uninstall BEFORE omarchy plugin remove." ' +
      '>/dev/null 2>&1 || true; ' +
      '  fi; ' +
      'fi; ' +
      // Enable what can run: double-tap cursor / auto-rotate / gestures
      // are optional and switch on here, on the next shell load, once
      // their requirement ('input' group, iio-sensor-proxy, lisgd) is
      // met; until then they stay disabled (no restart loops).
      '"$HOME/.config/hypr/scripts/tablet-services.sh"'
  }

  Process {
    id: runner
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(code) { root.deployed = code === 0 }
  }

  Component.onCompleted: run(deployCmd())

  IpcHandler {
    target: "tablet"

    function status(): string {
      return JSON.stringify({ deployed: root.deployed })
    }

    function deploy(): string {
      run(deployCmd())
      return "deploying"
    }

    function restart(): string {
      run('"$HOME/.config/hypr/scripts/tablet-services.sh" --restart')
      return "restarted"
    }
  }
}