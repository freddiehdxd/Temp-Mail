// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
import {Clipboard, Theme, ReceivedTime, setupInbox} from "./hooks/inbox"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"

// Heavy admin-only hooks (Chart.js, Tiptap/ProseMirror) are loaded on demand so
// visitors only download the core bundle.
function lazyHook(load) {
  return {
    mounted() {
      this.impl = load().then(mod => {
        const impl = mod.default
        impl.mounted.call(this)
        return impl
      })
    },
    updated() {
      this.impl.then(impl => impl.updated && impl.updated.call(this))
    },
    destroyed() {
      this.impl.then(impl => impl.destroyed && impl.destroyed.call(this))
    }
  }
}

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let Hooks = {}
Hooks.ChartHook = lazyHook(() => import("./hooks/chart"))
Hooks.TiptapHook = lazyHook(() => import("./hooks/tiptap"))

Hooks.Clipboard = Clipboard
Hooks.Theme = Theme
Hooks.ReceivedTime = ReceivedTime

function storedAddress() {
  try {
    return localStorage.getItem("tempmail_address") || ""
  } catch {
    return ""
  }
}

function rememberAddress(address) {
  try {
    if (address) localStorage.setItem("tempmail_address", address)
  } catch {
    // The current page can still use the address when storage is disabled.
  }
}

Hooks.TempMailPersist = {
  mounted() {
    this.handleEvent("tempmail_created", ({ address }) => rememberAddress(address))
    if (this.el.id === "top") {
      this.inbox = setupInbox(this)
      rememberAddress(this.el.dataset.address)
    } else {
      this.pushEvent("restore_or_generate", { address: storedAddress() })
    }
  },
  updated() { this.inbox?.update() },
  destroyed() { this.inbox?.destroy() }
}

const detailsState = new Map()

Hooks.PersistDetails = {
  mounted() {
    this.key = this.el.dataset.menuId || this.el.id
    if (detailsState.get(this.key)) this.el.open = true
    this.dismiss = e => {
      if (e.key === "Escape" || (e.type === "click" && !this.el.contains(e.target))) this.el.open = false
    }
    document.addEventListener("click", this.dismiss)
    document.addEventListener("keydown", this.dismiss)

    this.el.addEventListener("toggle", () => {
      detailsState.set(this.key, this.el.open)
    })

    // Close the menu when a link inside it is followed (live navigation keeps the element).
    this.el.addEventListener("click", e => {
      if (e.target.closest("a")) this.el.open = false
    })
  },
  updated() {
    if (detailsState.get(this.key)) this.el.open = true
  },
  destroyed() {
    detailsState.delete(this.key)
    document.removeEventListener("click", this.dismiss)
    document.removeEventListener("keydown", this.dismiss)
  }
}

function revealActiveNav() {
  const active = document.querySelector(".tm-shell > div > .overflow-x-auto [aria-current=page]")
  if (!active || !active.offsetWidth) return
  const strip = active.parentElement
  const tab = active.getBoundingClientRect()
  const bounds = strip.getBoundingClientRect()
  if (tab.left < bounds.left || tab.right > bounds.right) {
    strip.scrollLeft += tab.left - bounds.left - (bounds.width - tab.width) / 2
  }
}

window.addEventListener("phx:page-loading-stop", revealActiveNav)
window.addEventListener("DOMContentLoaded", revealActiveNav)
window.addEventListener("resize", revealActiveNav)

function syncHeader() {
  const header = document.querySelector("[data-site-header]")
  if (!header) return

  const scrolled = window.scrollY > 20
  header.classList.toggle("shadow-sm", scrolled)
  header.classList.toggle("border-transparent", !scrolled)
}

window.addEventListener("scroll", syncHeader, { passive: true })
window.addEventListener("phx:page-loading-stop", syncHeader)
window.addEventListener("DOMContentLoaded", syncHeader)

let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 10000,
  hooks: Hooks,
  params: root => {
    const params = {_csrf_token: csrfToken}
    // Live navigation joins with an empty root. Don't include an address
    // when Phoenix calls params without a root to build the socket URL.
    const home = root?.querySelector("#top.tm-home")
    if (home || (root && !root.isConnected)) {
      params.stored_address = storedAddress()
      params.rendered_address = home?.dataset.address || ""
    }
    return params
  }
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket
