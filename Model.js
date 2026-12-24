.pragma library

// Pure helpers for the NetBird panel: no QML, no I/O, no translated text.

var ICON_BIRD = "\u{F15C6}"
var ICON_BUSY = "\u{F04E6}"
var ICON_ON = "\u{F043E}"
var ICON_OFF = "\u{F043D}"
var ICON_EXIT = "\u{F0FC5}"
var ICON_DIRECT = "\u{F059F}"
var ICON_ROUTE = "\u{F046A}"
var ICON_ADDRESS = "\u{F0A60}"
var ICON_NAME = "\u{F0317}"
var ICON_SERVER = "\u{F048D}"
var ICON_RELAY = "\u{F04E1}"
var ICON_DNS = "\u{F01D6}"
var ICON_COPY = "\u{F018F}"
var ICON_REFRESH = "\u{F0450}"
var ICON_DOT = "\u{F0765}"
var ICON_DOT_EMPTY = "\u{F0766}"

var MAX_PEERS = 200
var MAX_NETWORKS = 100

function text(value, limit) {
  return typeof value === "string" ? value.slice(0, limit || 200) : ""
}

// Parse and bound one `omabird json` reading. Null when it isn't one.
function parse(raw) {
  var data
  try { data = JSON.parse(String(raw || "").trim()) } catch (e) { return null }
  if (!data || typeof data !== "object" || data.ok !== true || typeof data.daemon !== "string") return null

  var networks = []
  var list = Array.isArray(data.networks) ? data.networks : []
  for (var i = 0; i < list.length && networks.length < MAX_NETWORKS; i++) {
    var n = list[i]
    if (!n || typeof n.id !== "string" || n.id === "") continue
    var ranges = []
    if (Array.isArray(n.ranges))
      for (var r = 0; r < n.ranges.length && r < 20; r++) ranges.push(text(n.ranges[r], 80))
    networks.push({ id: text(n.id, 80), ranges: ranges, selected: n.selected === true, exit: n.exit === true })
  }

  var peers = []
  var details = data.peers && Array.isArray(data.peers.details) ? data.peers.details : []
  for (var j = 0; j < details.length && peers.length < MAX_PEERS; j++) {
    var p = details[j]
    if (!p) continue
    peers.push({
      fqdn: text(p.fqdn),
      ip: text(p.ip, 64),
      status: text(p.status, 32),
      type: text(p.type, 32),
      latencyMs: typeof p.latencyMs === "number" && isFinite(p.latencyMs) ? p.latencyMs : 0
    })
  }
  peers.sort(function(a, b) {
    var ac = a.status === "Connected" ? 0 : 1, bc = b.status === "Connected" ? 0 : 1
    return ac !== bc ? ac - bc : a.fqdn.localeCompare(b.fqdn)
  })

  var dns = []
  var servers = Array.isArray(data.dns) ? data.dns : []
  for (var k = 0; k < servers.length && k < 20; k++) {
    var d = servers[k]
    if (!d || !Array.isArray(d.servers)) continue
    for (var s = 0; s < d.servers.length && s < 8; s++) {
      var host = text(d.servers[s], 64).replace(/:53$/, "")
      if (host !== "" && dns.indexOf(host) < 0) dns.push(host)
    }
  }

  var management = data.management || {}
  var signal = data.signal || {}
  var relays = data.relays || {}
  return {
    daemon: text(data.daemon, 32),
    profile: text(data.profile, 64),
    ip: text(data.ip, 64),
    fqdn: text(data.fqdn),
    version: text(data.version, 32),
    management: { url: text(management.url), connected: management.connected === true },
    signal: { connected: signal.connected === true },
    relays: { total: Number(relays.total) || 0, available: Number(relays.available) || 0 },
    dns: dns,
    peersTotal: data.peers ? Number(data.peers.total) || 0 : 0,
    peersConnected: data.peers ? Number(data.peers.connected) || 0 : 0,
    peers: peers,
    networks: networks,
    networksLive: data.networksLive === true
  }
}

// One word for the whole connection:
//   connected   up, and the management and signal servers answer
//   degraded    up, but one of those servers doesn't
//   connecting  the daemon is on its way up
//   login       the daemon wants a login before it will connect
//   down        idle
//   nodaemon    the daemon isn't answering at all
function state(status) {
  if (!status || status.daemon === "unreachable" || status.daemon === "") return "nodaemon"
  if (status.daemon === "Connected")
    return status.management.connected && status.signal.connected ? "connected" : "degraded"
  if (status.daemon === "Connecting") return "connecting"
  if (status.daemon === "NeedsLogin" || status.daemon === "LoginFailed" || status.daemon === "SessionExpired") return "login"
  return "down"
}

function exits(status) {
  return status ? status.networks.filter(function(n) { return n.exit }) : []
}

function routes(status) {
  return status ? status.networks.filter(function(n) { return !n.exit }) : []
}

// The selected exit node's id, or "" for none. With more than one selected
// (the CLI allows it) the first is named.
function selectedExit(status) {
  var list = exits(status)
  for (var i = 0; i < list.length; i++) if (list[i].selected) return list[i].id
  return ""
}

function address(status) {
  return status ? status.ip.replace(/\/\d+$/, "") : ""
}

function shortName(fqdn) {
  var name = String(fqdn || "")
  var dot = name.indexOf(".")
  return dot > 0 ? name.slice(0, dot) : name
}

function hostOf(url) {
  return String(url || "").replace(/^[a-z]+:\/\//, "").replace(/:\d+$/, "")
}
