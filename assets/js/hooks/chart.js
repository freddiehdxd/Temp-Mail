import { Chart, registerables } from "chart.js"
Chart.register(...registerables)

function buildGradient({chart}, color) {
  if (!chart.chartArea) return color.from
  const gradient = chart.ctx.createLinearGradient(0, chart.chartArea.top, 0, chart.chartArea.bottom)
  gradient.addColorStop(0, color.from)
  gradient.addColorStop(1, color.to)
  return gradient
}

const ChartHook = {
  mounted() {
    const config = JSON.parse(this.el.dataset.config)
    const ctx = this.el.getContext("2d")

    if (config.data && config.data.datasets) {
      config.data.datasets.forEach((ds) => {
        if (ds._gradient) {
          const fill = ds._gradient
          ds.backgroundColor = area => buildGradient(area, fill)
          delete ds._gradient
        }
      })
    }

    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) config.options.animation = false
    Chart.defaults.font.family = getComputedStyle(this.el).fontFamily
    this.chart = new Chart(ctx, config)
    this.syncTheme = () => {
      const styles = getComputedStyle(document.documentElement)
      const label = styles.getPropertyValue("--sub").trim()
      const line = styles.getPropertyValue("--line").trim()
      // Resolve light-dark() for the canvas context.
      const resolve = color => {
        this.el.style.color = color
        return getComputedStyle(this.el).color
      }
      const text = resolve(label)
      const border = resolve(line)
      this.el.style.removeProperty("color")
      const {plugins, scales} = this.chart.options
      if (plugins.legend) plugins.legend.labels.color = text
      Object.values(scales || {}).forEach(scale => {
        scale.ticks.color = text
        scale.grid.color = border
      })
      this.chart.update("none")
    }
    this.syncTheme()
    this.themeObserver = new MutationObserver(this.syncTheme)
    this.themeObserver.observe(document.documentElement, {attributes: true, attributeFilter: ["data-theme"]})
    this.themeMedia = window.matchMedia("(prefers-color-scheme: dark)")
    this.themeMedia.addEventListener("change", this.syncTheme)

    this.handleEvent(`chart-update-${this.el.id}`, (payload) => {
      this.chart.data.labels = payload.labels
      payload.datasets.forEach((incoming, i) => {
        if (this.chart.data.datasets[i]) {
          this.chart.data.datasets[i].data = incoming.data
        }
      })
      this.chart.update("none")
    })
  },

  updated() {
    const config = JSON.parse(this.el.dataset.config)
    this.chart.data.labels = config.data.labels
    config.data.datasets.forEach((ds, i) => {
      if (ds._gradient) {
        const fill = ds._gradient
        ds.backgroundColor = area => buildGradient(area, fill)
        delete ds._gradient
      }
      if (this.chart.data.datasets[i]) {
        Object.assign(this.chart.data.datasets[i], ds)
      }
    })
    this.chart.update()
  },

  destroyed() {
    this.themeObserver?.disconnect()
    this.themeMedia?.removeEventListener("change", this.syncTheme)
    if (this.chart) {
      this.chart.destroy()
      this.chart = null
    }
  },
}

export default ChartHook
