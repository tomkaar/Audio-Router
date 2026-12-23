/**
 * Barberry, the app icon's palette (assets/icon-app.svg at the repo root),
 * from light to dark.
 */
export const BARBERRY = {
  crimson: "#B74454",
  berry: "#9B354C",
  mulberry: "#71365B",
  plum: "#55233E",
  night: "#180F20",
} as const

/**
 * The app icon's background as CSS: two soft glows (crimson top left,
 * mulberry top right) over a diagonal berry → plum → night base. The first
 * layer is drawn on top. ArloweIcon draws the same thing in SVG.
 */
export const BARBERRY_GRADIENT = `
  radial-gradient(ellipse at 10% 20%, ${BARBERRY.crimson} 0%, transparent 70%),
  radial-gradient(ellipse at 95% 5%, ${BARBERRY.mulberry} 0%, transparent 75%),
  linear-gradient(135deg, ${BARBERRY.berry} 0%, ${BARBERRY.plum} 48%, ${BARBERRY.night} 100%)
`
