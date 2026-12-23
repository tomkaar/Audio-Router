/**
 * Scrolls the element with this id into the middle of the screen, and once
 * the scroll has come to rest, pulses it once (.pulse-once in styles.css) and
 * moves focus to it, so keyboard and screen reader users land there too.
 *
 * The scroll is smooth through html's scroll-behavior (styles.css), which is
 * off for people who ask for reduced motion: then it jumps, and the pulse
 * follows right away.
 */
export async function scrollToAndPulse(id: string) {
  const element = document.getElementById(id)
  if (!element) return

  const resting = scrollEnd()
  element.scrollIntoView({ block: "center" })
  await resting

  element.focus({ preventScroll: true })
  // Remove and re-add, with a reflow in between, so a second click pulses
  // again.
  element.classList.remove("pulse-once")
  void element.offsetWidth
  element.classList.add("pulse-once")
  element.addEventListener(
    "animationend",
    () => element.classList.remove("pulse-once"),
    { once: true }
  )
}

/**
 * Resolves when the page stops scrolling: on scrollend where the browser has
 * it, otherwise once no scroll event has come for 150 ms. Also resolves after
 * 150 ms if there is nothing to scroll (the element is already in place).
 */
function scrollEnd() {
  return new Promise<void>((resolve) => {
    let timer = 0
    const done = () => {
      window.clearTimeout(timer)
      window.removeEventListener("scroll", restart)
      window.removeEventListener("scrollend", done)
      resolve()
    }
    const restart = () => {
      window.clearTimeout(timer)
      timer = window.setTimeout(done, 150)
    }
    window.addEventListener("scroll", restart, { passive: true })
    window.addEventListener("scrollend", done)
    restart()
  })
}
