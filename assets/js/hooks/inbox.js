function animateOnce(element, name) {
  if (!element) return
  element.classList.add(name)
  element.addEventListener("animationend", () => element.classList.remove(name), {once: true})
}

export const ReceivedTime = {
  mounted() { this.renderTime() },
  updated() { this.renderTime() },
  renderTime() {
    const time = new Date(this.el.dateTime)
    const locale = this.el.dataset.localTime || "en"
    if (!Number.isFinite(time.valueOf())) return
    const today = time.toDateString() === new Date().toDateString()
    const format = today ? {hour: "numeric", minute: "2-digit"} : {month: "short", day: "numeric"}
    this.el.title = time.toLocaleString(locale)
    this.el.textContent = this.el.closest(".tm-row") ? time.toLocaleString(locale, format) : this.el.title
  }
}

function announce(message, quiet = false) {
  let status = document.getElementById("tm-status")
  if (!status) {
    status = document.createElement("div")
    status.id = "tm-status"
    status.setAttribute("role", "status")
    document.body.append(status)
  }
  status.classList.toggle("sr-only", quiet)
  status.textContent = message
  status.hidden = false
  clearTimeout(status.timeout)
  status.timeout = setTimeout(() => { status.hidden = true }, 2400)
}

export const Clipboard = {
  mounted() {
    this.el.addEventListener("click", async () => {
      const value = this.el.dataset.copy
      if (!value) return
      try {
        await navigator.clipboard.writeText(value)
        const result = this.el.closest("[data-copied]")?.dataset.copied || "Copied!"
        const button = this.el.id === "copy-address" ? document.getElementById("copy-address-button") : this.el
        const inline = button?.matches(".tm-actions button, .tm-code")
        if (inline && button.dataset.copy === value) {
          clearTimeout(button.copyTimer)
          button.copiedValue = value
          button.dataset.success = result
          button.copyTimer = setTimeout(() => button.removeAttribute("data-success"), 1650)
        }
        announce(result, inline)
      } catch {
        window.prompt("Copy this text", value)
      }
    })
  },
  updated() {
    if (this.el.dataset.copy !== this.el.copiedValue) this.el.removeAttribute("data-success")
  },
  destroyed() { clearTimeout(this.el.copyTimer) }
}

export const Theme = {
  mounted() {
    this.el.addEventListener("click", () => {
      const root = document.documentElement
      const dark = getComputedStyle(root).colorScheme === "dark"
      root.dataset.theme = dark ? "light" : "dark"
      try { localStorage.setItem("tm-theme", root.dataset.theme) } catch {}
    })
  }
}

async function showQR(root) {
  const image = root.querySelector("#qr-image")
  image.textContent = "…"
  try {
    const {default: qrcode} = await import("qrcode-generator")
    const qr = qrcode(0, "M")
    qr.addData(root.dataset.address)
    qr.make()
    const img = new Image()
    img.src = qr.createDataURL(6)
    img.alt = "QR code for " + root.dataset.address
    image.replaceChildren(img)
  } catch {
    image.textContent = "QR code unavailable. Copy the address instead."
  }
}

export function setupInbox(hook) {
  const root = hook.el
  const controller = new AbortController()
  const opts = {signal: controller.signal}
  let alerts = false
  const bell = () => root.querySelector("#mail-alerts")

  hook.handleEvent("mail_received", ({id}) => {
    animateOnce(document.getElementById("message-" + id), "is-arriving")
    if (!alerts || !document.hidden || Notification.permission !== "granted") return
    try {
      new Notification("TempMail Central", {body: "New email in your temporary inbox", tag: "tempmail"})
    } catch {
      alerts = false
      announce("Notifications are unavailable in this browser.")
    }
  })

  async function toggleAlerts() {
    if (!("Notification" in window)) return announce("Notifications are unavailable in this browser.")
    try {
      alerts = !alerts && (await Notification.requestPermission()) === "granted"
      bell()?.setAttribute("aria-pressed", String(alerts))
      announce(alerts ? "Notifications on while this tab is open" : "Notifications off")
    } catch {
      announce("Notifications are unavailable in this browser.")
    }
  }

  root.addEventListener("click", event => {
    const button = event.target.closest("button")
    if (!button) return
    if (button.id === "tm-refresh") animateOnce(button, "is-refreshing")
    if (button.classList.contains("tm-open")) lastRow = button.parentElement.id
    if (button.hasAttribute("data-close")) button.closest("dialog").close()
    if (button.dataset.dialog) {
      document.getElementById(button.dataset.dialog).showModal()
      if (button.id === "show-qr") showQR(root)
    }
    if (button.id === "mail-alerts") toggleAlerts()
  }, opts)

  window.addEventListener("keydown", e => {
    if (e.key === "Escape" && !document.querySelector("dialog[open],details[open] summary:focus")) {
      root.querySelector(".tm-reader [phx-click=back]")?.click()
    }
    if (!e.altKey || e.repeat || e.ctrlKey || e.metaKey || root.querySelector("dialog[open]") ||
        e.target.closest("input,textarea,select,[contenteditable]")) return
    const selector = {KeyR: "#tm-refresh", KeyC: "#copy-address-button", KeyN: "[data-dialog=new-address]"}[e.code]
    if (selector) {
      e.preventDefault()
      root.querySelector(selector)?.click()
    }
  }, opts)

  let lastRow
  let reading = false
  let address = root.dataset.address
  return {
    update() {
      if (root.dataset.address !== address) {
        address = root.dataset.address
        lastRow = null
        animateOnce(root.querySelector(".tm-horizon"), "is-flying")
        animateOnce(root.querySelector(".tm-address"), "is-changing")
        // Only the QR code and extension choices belong to the previous address.
        root.querySelector("#address-qr[open], #extend-address[open]")?.close()
      }
      const reader = root.querySelector("#tm-reader")
      if (Boolean(reader) !== reading) {
        reading = Boolean(reader)
        const target = reader?.querySelector("[phx-click=back]") ||
          document.getElementById(lastRow)?.querySelector(".tm-open") || root.querySelector("#tm-refresh")
        target?.focus({preventScroll: true})
        if (target) {
          const rect = target.getBoundingClientRect()
          if (rect.top < 86 || rect.bottom > innerHeight - 90) target.scrollIntoView({block:"center"})
        }
      }
      if (alerts) bell()?.setAttribute("aria-pressed", "true")
    },
    destroy() { controller.abort() }
  }
}
