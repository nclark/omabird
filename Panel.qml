import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Panel {
  id: nb
  moduleName: "io.github.nclark.omabird"
  ipcTarget: "io.github.nclark.omabird"
  manageIpc: false

  // ---- Configuration ------------------------------------------------------
  // All NetBird access goes through the bundled omabird script, resolved
  // beside this file and run via bash so a lost exec bit doesn't matter.
  readonly property string cli: String(Qt.resolvedUrl("omabird")).replace(/^file:\/\//, "")
  readonly property int refreshSeconds: Math.max(2, parseInt(setting("refreshSeconds", 5), 10) || 5)
  readonly property bool showExitName: setting("showExitName", true) !== false

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ---- State --------------------------------------------------------------
  // The last good reading is kept across failed polls, so a hiccup leaves the
  // last known state on the bar instead of blanking it.
  property var status: null
  property bool everLoaded: false
  property bool failed: false

  property string busyVerb: ""     // "", up, down, exit, route
  property string busyTarget: ""   // the exit node or network being changed
  property string message: ""
  property bool messageIsError: false

  readonly property string connection: Model.state(status)
  readonly property bool up: connection === "connected" || connection === "degraded"
  readonly property bool busy: busyVerb !== ""
  readonly property bool canDrive: everLoaded && !busy && connection !== "nodaemon" && connection !== "login"
  readonly property var exitNodes: Model.exits(status)
  readonly property var routeList: Model.routes(status)
  readonly property string selectedExit: Model.selectedExit(status)
  readonly property string address: Model.address(status)

  readonly property color fg: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(fg, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property string stateText: {
    if (busy) return strings.t("busy." + busyVerb)
    if (!everLoaded) return strings.t(failed ? "state.failed" : "state.loading")
    return strings.t("state." + connection)
  }

  // Where the internet goes out, while up.
  readonly property string egressText: selectedExit !== "" ? strings.t("via").arg(selectedExit) : strings.t("direct")

  readonly property string heroMeta: up && !busy ? stateText + "  ·  " + egressText : stateText

  readonly property string hintText: connection === "login" ? strings.t("hint.login")
    : connection === "nodaemon" && everLoaded ? strings.t("hint.nodaemon") : ""

  readonly property string tooltipText: strings.t("title") + " — " + heroMeta

  function stateColor() {
    if (connection === "degraded" || connection === "login") return urgent
    if (!up) return dim
    return fg
  }

  function flash(text, isError) {
    message = text
    messageIsError = isError === true
    messageTimer.restart()
  }

  function copy(value) {
    var text = String(value || "")
    if (text === "") return
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(text) + " | wl-copy"])
    flash(strings.t("copied").arg(text), false)
  }

  // ---- Reading ------------------------------------------------------------
  function refresh() {
    if (statusProc.running) return
    statusProc.command = ["bash", nb.cli, "json"]
    statusProc.running = true
  }

  // A bar exists per monitor, each with its own copy of this widget; after a
  // change they all read again instead of waiting for their next poll.
  function refreshAll() {
    var items = bar && typeof bar.moduleWidgets === "function" ? bar.moduleWidgets(moduleName) : [nb]
    for (var i = 0; i < items.length; i++)
      if (items[i] && typeof items[i].refresh === "function") items[i].refresh()
  }

  Process {
    id: statusProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parse(text)
        if (parsed) {
          nb.status = parsed
          nb.everLoaded = true
          nb.failed = false
        } else {
          nb.failed = true
        }
      }
    }
    onExited: function(exitCode) { if (exitCode !== 0) nb.failed = true }
  }

  // Faster while the panel is open or the daemon is on its way up.
  Timer {
    interval: (nb.opened || nb.connection === "connecting" ? 2 : nb.refreshSeconds) * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: nb.refresh()
  }

  // ---- Driving ------------------------------------------------------------
  function drive(verb, args, target, doneText) {
    if (driveProc.running) return
    busyVerb = verb
    busyTarget = target || ""
    message = ""
    messageIsError = false
    driveProc.doneText = doneText
    driveProc.reported = false
    driveProc.command = ["bash", nb.cli, verb].concat(args || [])
    driveProc.running = true
  }

  function connect() {
    if (canDrive && !up) drive("up", [], "", strings.t("done.up"))
  }

  function disconnect() {
    if (canDrive && connection !== "down") drive("down", [], "", strings.t("done.down"))
  }

  function toggleConnection() {
    if (up || connection === "connecting") disconnect()
    else connect()
  }

  // id "" means no exit node. When down this also connects, so picking an
  // exit node is the one step for "get me online through this one".
  function chooseExit(id) {
    if (!canDrive) return
    if (up && id === selectedExit) return
    drive("exit", [id === "" ? "none" : id], id === "" ? "none" : id,
      id === "" ? strings.t("done.exitNone") : strings.t("done.exit").arg(id))
  }

  function chooseExitNumber(number) {
    if (number === 0) chooseExit("")
    else if (number <= exitNodes.length) chooseExit(exitNodes[number - 1].id)
  }

  function setRoute(id, on) {
    if (!canDrive || !up) return
    drive("route", [id, on ? "on" : "off"], id, strings.t("done.route"))
  }

  // Result and exit can arrive in either order: the stream carries the
  // specific message, the exit only a fallback for when it said nothing.
  Process {
    id: driveProc
    property string doneText: ""
    property bool reported: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var result = null
        try { result = JSON.parse(String(text || "").trim()) } catch (e) {}
        if (!result) return
        driveProc.reported = true
        if (result.ok === true) nb.flash(driveProc.doneText, false)
        else nb.flash(typeof result.error === "string" && result.error !== "" ? result.error.slice(0, 300) : strings.t("failed"), true)
      }
    }
    onExited: function(exitCode) {
      nb.busyVerb = ""
      nb.busyTarget = ""
      if (exitCode !== 0 && !driveProc.reported) nb.flash(strings.t("failed"), true)
      nb.refreshAll()
    }
  }

  Timer {
    id: messageTimer
    interval: nb.messageIsError ? 8000 : 2500
    onTriggered: nb.message = ""
  }

  onOpenedChanged: if (opened) refresh()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  IpcHandler {
    target: "io.github.nclark.omabird"

    function open(): void { nb.open() }
    function close(): void { nb.close() }
    function toggle(): void { nb.toggle() }
    function refresh(): void { nb.refreshAll() }
    function toggleConnection(): void { nb.toggleConnection() }
    function up(): void { nb.connect() }
    function down(): void { nb.disconnect() }
    function exit(name: string): void { nb.chooseExit(name === "none" ? "" : name) }
    function status(): string { return nb.tooltipText }
  }

  // ---- Bar ----------------------------------------------------------------
  // Normal when connected, urgent when up but the servers don't answer or a
  // login is needed, dimmed when down. The exit node's name sits beside it.
  BarIconButton {
    id: button
    anchors.fill: parent
    bar: nb.bar
    text: nb.busy || nb.connection === "connecting" ? Model.ICON_BUSY : Model.ICON_BIRD
    labelText: nb.showExitName && nb.up && !nb.vertical ? nb.selectedExit : ""
    active: nb.connection === "degraded" || nb.connection === "login"
    dimmed: !nb.up && !nb.busy && nb.connection !== "connecting" && nb.connection !== "login"
    tooltipText: nb.opened ? "" : nb.tooltipText
    onPressed: function(b) {
      if (b === Qt.RightButton) nb.toggleConnection()
      else if (b === Qt.MiddleButton) nb.refresh()
      else nb.toggle()
    }
  }

  readonly property bool vertical: bar ? bar.vertical === true : false

  // ---- Panel --------------------------------------------------------------
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: nb
    bar: nb.bar
    open: nb.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(640))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: nb.close()
      onTabRequested: function(direction) { nb.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "t" || t === "T") nb.toggleConnection()
        else if (t === "r" || t === "R") nb.refresh()
        else if (t === "c" || t === "C") nb.copy(nb.address)
        else if (t.length === 1 && t >= "0" && t <= "9") nb.chooseExitNumber(parseInt(t, 10))
      }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(12)

          // ---------- Hero: state · egress · peers · switch ----------
          PanelHero {
            width: parent.width
            title: strings.t("title")
            meta: nb.heroMeta
            detail: nb.up && nb.status ? nb.status.peersConnected + "/" + nb.status.peersTotal : ""
            foreground: nb.fg
            fontFamily: nb.fontFamily
            iconOpacity: nb.up ? 1.0 : 0.5

            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: nb.busy ? Model.ICON_BUSY : Model.ICON_BIRD
                color: nb.stateColor()
                font.family: nb.fontFamily
                font.pixelSize: Style.font.display
              }
            }

            trailingControl: Component {
              ToggleSwitch {
                id: powerSwitch
                visible: nb.everLoaded && nb.connection !== "nodaemon" && nb.connection !== "login"
                checked: nb.busyVerb === "up" || nb.busyVerb === "exit" ? true : nb.busyVerb === "down" ? false : nb.up
                busy: nb.busyVerb === "up" || nb.busyVerb === "down" || nb.connection === "connecting"
                interactive: nb.canDrive
                foreground: nb.fg
                onToggled: nb.toggleConnection()

                PanelToolTip {
                  visible: powerSwitch.containsMouse
                  text: strings.t(nb.up ? "tooltip.disconnect" : "tooltip.connect")
                  fontFamily: nb.fontFamily
                }
              }
            }
          }

          Note {
            visible: nb.message !== ""
            text: nb.message
            color: nb.messageIsError ? nb.urgent : nb.dim
          }

          Note {
            visible: nb.hintText !== ""
            text: nb.hintText
          }

          // ---------- Exit node ----------
          PanelSeparator { foreground: nb.fg }

          Column {
            width: parent.width
            spacing: Style.space(4)

            PanelSectionHeader {
              text: strings.t("section.exit")
              foreground: nb.fg
              fontFamily: nb.fontFamily
            }

            Repeater {
              model: nb.exitNodes
              ExitRow {
                required property var modelData
                required property int index
                width: column.width
                exitId: modelData.id
                label: modelData.id
                number: index + 1
                chosen: modelData.selected
              }
            }

            ExitRow {
              visible: nb.exitNodes.length > 0
              width: column.width
              exitId: ""
              label: strings.t("exit.none")
              sublabel: strings.t("exit.noneDetail")
              number: 0
              icon: Model.ICON_DIRECT
              chosen: nb.selectedExit === ""
            }

            Note {
              visible: nb.exitNodes.length === 0
              text: strings.t("exit.unknown")
            }
          }

          // ---------- Other networks ----------
          PanelSeparator {
            visible: routesSection.visible
            foreground: nb.fg
          }

          Column {
            id: routesSection
            visible: nb.routeList.length > 0
            width: parent.width
            spacing: Style.space(4)

            PanelSectionHeader {
              text: strings.t("section.networks")
              foreground: nb.fg
              fontFamily: nb.fontFamily
            }

            Repeater {
              model: nb.routeList
              RouteRow {
                required property var modelData
                width: column.width
                network: modelData
              }
            }
          }

          // ---------- Connection ----------
          PanelSeparator {
            visible: connectionSection.visible
            foreground: nb.fg
          }

          Column {
            id: connectionSection
            visible: nb.status !== null && nb.connection !== "nodaemon"
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: strings.t("section.connection")
              foreground: nb.fg
              fontFamily: nb.fontFamily
            }

            InfoRow {
              visible: nb.address !== ""
              icon: Model.ICON_ADDRESS
              label: strings.t("row.address")
              value: nb.address
              copyValue: nb.address
            }

            InfoRow {
              visible: nb.status !== null && nb.status.fqdn !== ""
              icon: Model.ICON_NAME
              label: strings.t("row.name")
              value: nb.status ? nb.status.fqdn : ""
              copyValue: nb.status ? nb.status.fqdn : ""
            }

            InfoRow {
              visible: nb.status !== null && nb.status.management.url !== ""
              icon: Model.ICON_SERVER
              label: strings.t("row.server")
              value: nb.status ? Model.hostOf(nb.status.management.url) : ""
              valueColor: nb.connection === "degraded" ? nb.urgent : nb.fg
            }

            InfoRow {
              visible: nb.up && nb.status.relays.total > 0
              icon: Model.ICON_RELAY
              label: strings.t("row.relays")
              value: nb.status ? strings.t("relays.value").arg(nb.status.relays.available).arg(nb.status.relays.total) : ""
              valueColor: nb.status && nb.status.relays.available === 0 ? nb.urgent : nb.fg
            }

            InfoRow {
              visible: nb.up && nb.status.dns.length > 0
              icon: Model.ICON_DNS
              label: strings.t("row.dns")
              value: nb.status ? nb.status.dns.join(", ") : ""
            }
          }

          // ---------- Peers ----------
          PanelSeparator {
            visible: peersSection.visible
            foreground: nb.fg
          }

          Column {
            id: peersSection
            visible: nb.up && nb.status.peers.length > 0
            width: parent.width
            spacing: Style.space(2)

            Item {
              width: parent.width
              implicitHeight: peersHeader.implicitHeight + Style.space(4)

              PanelSectionHeader {
                id: peersHeader
                text: strings.t("section.peers")
                foreground: nb.fg
                fontFamily: nb.fontFamily
                anchors.left: parent.left
              }

              Text {
                anchors.right: parent.right
                anchors.verticalCenter: peersHeader.verticalCenter
                text: nb.status ? strings.t("peers.count").arg(nb.status.peersConnected).arg(nb.status.peersTotal) : ""
                textFormat: Text.PlainText
                color: nb.dim
                font.family: nb.fontFamily
                font.pixelSize: Style.font.caption
              }
            }

            Repeater {
              model: nb.up ? nb.status.peers : []
              PeerRow {
                required property var modelData
                width: column.width
                peer: modelData
              }
            }
          }

          // ---------- Footer ----------
          Item {
            width: parent.width
            implicitHeight: refreshButton.implicitHeight

            Text {
              anchors.left: parent.left
              anchors.right: refreshButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("keys")
              textFormat: Text.PlainText
              color: nb.dim
              opacity: 0.8
              font.family: nb.fontFamily
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }

            PanelActionButton {
              id: refreshButton
              anchors.right: parent.right
              iconText: Model.ICON_REFRESH
              tooltipText: strings.t("tooltip.refresh")
              foreground: nb.fg
              fontFamily: nb.fontFamily
              onClicked: nb.refresh()
            }
          }
        }
      }
    }
  }

  // ---- Row components -----------------------------------------------------
  component Note: Text {
    width: parent ? parent.width : implicitWidth
    textFormat: Text.PlainText
    color: nb.dim
    font.family: nb.fontFamily
    font.pixelSize: Style.font.bodySmall
    wrapMode: Text.WordWrap
  }

  // One choice in the exit node list. Exactly one is chosen at a time; the
  // whole row is the click target.
  component ExitRow: Item {
    id: exitRow
    property string exitId: ""
    property string label: ""
    property string sublabel: ""
    property string icon: Model.ICON_EXIT
    property int number: 0
    property bool chosen: false
    readonly property bool working: nb.busyVerb === "exit" && nb.busyTarget === (exitId === "" ? "none" : exitId)
    readonly property string stateLabel: !chosen ? "" : strings.t(nb.up ? "exit.active" : "exit.chosen")

    implicitHeight: exitLabels.implicitHeight + Style.space(12)
    opacity: nb.canDrive || working ? 1.0 : 0.6

    Rectangle {
      anchors.fill: parent
      radius: Style.cornerRadius
      color: exitRow.chosen && nb.up ? Util.alpha(nb.accent, 0.14)
           : exitRow.chosen ? Util.alpha(nb.fg, 0.08)
           : exitMouse.containsMouse && nb.canDrive ? Util.alpha(nb.fg, 0.05) : "transparent"
    }

    MouseArea {
      id: exitMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: nb.canDrive ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: nb.chooseExit(exitRow.exitId)
    }

    Text {
      id: exitRadio
      anchors.left: parent.left
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: exitRow.working ? Model.ICON_BUSY : exitRow.chosen ? Model.ICON_ON : Model.ICON_OFF
      textFormat: Text.PlainText
      color: exitRow.chosen && nb.up ? nb.accent : nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.heading
    }

    Column {
      id: exitLabels
      anchors.left: exitRadio.right
      anchors.leftMargin: Style.space(10)
      anchors.right: exitKey.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(1)

      Text {
        width: parent.width
        text: exitRow.label
        textFormat: Text.PlainText
        color: nb.fg
        font.family: nb.fontFamily
        font.pixelSize: Style.font.body
        font.bold: exitRow.chosen
        elide: Text.ElideRight
      }

      Text {
        width: parent.width
        visible: text !== ""
        text: exitRow.stateLabel !== "" && exitRow.sublabel !== "" ? exitRow.stateLabel + "  ·  " + exitRow.sublabel
            : exitRow.stateLabel !== "" ? exitRow.stateLabel : exitRow.sublabel
        textFormat: Text.PlainText
        color: nb.dim
        font.family: nb.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }

    Text {
      id: exitKey
      anchors.right: parent.right
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      visible: exitRow.number <= 9
      text: String(exitRow.number)
      textFormat: Text.PlainText
      color: nb.dim
      opacity: 0.7
      font.family: nb.fontFamily
      font.pixelSize: Style.font.caption
    }
  }

  // A non-exit network (a routed subnet or domain set) with its own switch.
  component RouteRow: Item {
    id: routeRow
    property var network: null
    readonly property string networkId: network ? network.id : ""

    implicitHeight: Math.max(routeLabels.implicitHeight, routeSwitch.implicitHeight) + Style.space(10)

    Text {
      id: routeIcon
      anchors.left: parent.left
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: Model.ICON_ROUTE
      textFormat: Text.PlainText
      color: nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.heading
    }

    Column {
      id: routeLabels
      anchors.left: routeIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: routeSwitch.left
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(1)

      Text {
        width: parent.width
        text: routeRow.networkId
        textFormat: Text.PlainText
        color: nb.fg
        font.family: nb.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }

      Text {
        width: parent.width
        text: routeRow.network ? routeRow.network.ranges.join(", ") : ""
        textFormat: Text.PlainText
        color: nb.dim
        font.family: nb.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }

    ToggleSwitch {
      id: routeSwitch
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      checked: routeRow.network !== null && routeRow.network.selected
      busy: nb.busyVerb === "route" && nb.busyTarget === routeRow.networkId
      interactive: nb.canDrive && nb.up
      opacity: nb.up ? 1.0 : 0.5
      foreground: nb.fg
      onToggled: nb.setRoute(routeRow.networkId, !routeRow.network.selected)
    }
  }

  component InfoRow: Item {
    id: row
    property string icon: ""
    property string label: ""
    property string value: ""
    property color valueColor: nb.fg
    property string copyValue: ""

    width: parent ? parent.width : implicitWidth
    implicitHeight: Math.max(valueText.implicitHeight, copyButton.visible ? copyButton.height : 0)

    Text {
      id: iconText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(20)
      text: row.icon
      textFormat: Text.PlainText
      color: nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.body
    }

    Text {
      id: labelText
      anchors.left: iconText.right
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(84)
      text: row.label
      textFormat: Text.PlainText
      color: nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Text {
      id: valueText
      anchors.left: labelText.right
      anchors.right: copyButton.visible ? copyButton.left : parent.right
      anchors.rightMargin: copyButton.visible ? Style.space(6) : 0
      anchors.verticalCenter: parent.verticalCenter
      text: row.value
      textFormat: Text.PlainText
      color: row.valueColor
      font.family: nb.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    PanelActionButton {
      id: copyButton
      visible: row.copyValue !== ""
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      iconText: Model.ICON_COPY
      tooltipText: strings.t("tooltip.copy")
      foreground: nb.fg
      fontFamily: nb.fontFamily
      fontSize: Style.font.bodySmall
      onClicked: nb.copy(row.copyValue)
    }
  }

  // One peer; a click copies its address.
  component PeerRow: Item {
    id: peerRow
    property var peer: null
    readonly property bool live: peer !== null && peer.status === "Connected"
    readonly property string trailing: {
      if (!peer) return ""
      if (!live) return strings.t(peer.status === "Connecting" ? "peer.connecting" : "peer.idle")
      var parts = []
      if (peer.type !== "" && peer.type !== "-") parts.push(peer.type)
      if (peer.latencyMs > 0) parts.push(strings.t("peer.latency").arg(I18n.formatNumber(peer.latencyMs, peer.latencyMs < 10 ? 1 : 0)))
      return parts.join("  ·  ")
    }

    implicitHeight: peerName.implicitHeight + Style.space(8)

    Rectangle {
      anchors.fill: parent
      radius: Style.cornerRadius
      color: peerMouse.containsMouse ? Util.alpha(nb.fg, 0.05) : "transparent"
    }

    MouseArea {
      id: peerMouse
      anchors.fill: parent
      hoverEnabled: true
      onClicked: if (peerRow.peer) nb.copy(peerRow.peer.ip)
    }

    Text {
      id: peerDot
      anchors.left: parent.left
      anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: peerRow.live ? Model.ICON_DOT : Model.ICON_DOT_EMPTY
      textFormat: Text.PlainText
      color: peerRow.live ? nb.accent : nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.caption
    }

    Text {
      id: peerName
      anchors.left: peerDot.right
      anchors.leftMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, parent.width * 0.4)
      text: peerRow.peer ? Model.shortName(peerRow.peer.fqdn) : ""
      textFormat: Text.PlainText
      color: peerRow.live ? nb.fg : nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }

    Text {
      anchors.left: peerName.right
      anchors.leftMargin: Style.space(10)
      anchors.right: peerTrailing.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: peerRow.peer ? peerRow.peer.ip : ""
      textFormat: Text.PlainText
      color: nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.bodySmall
      elide: Text.ElideRight
    }

    Text {
      id: peerTrailing
      anchors.right: parent.right
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: peerRow.trailing
      textFormat: Text.PlainText
      color: nb.dim
      font.family: nb.fontFamily
      font.pixelSize: Style.font.caption
    }
  }
}
