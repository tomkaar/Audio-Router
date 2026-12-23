import { useEffect, useRef, useState } from "react"
import type { CSSProperties } from "react"

import { BARBERRY_GRADIENT } from "@/lib/barberry"

import styles from "./arlowe-intro.module.css"

type Phase = "waiting" | "painting" | "painted" | "finished"

export interface ArloweIntroProps {
  /** URL of the prepared, one-second, rotated luminance-mask video. */
  src?: string
  /**
   * Width and height in CSS pixels, or a CSS length. Leave it out to size the
   * icon with a class (className="w-24 sm:w-32").
   */
  size?: number | string
  /**
   * Extra zoom of the brush mask only. The default video already has a 120%
   * zoom and an off-centre crop baked in, so 1 shows it as prepared.
   */
  zoom?: number
  /** Any CSS background, including a mesh gradient or an image. */
  background?: string
  /** Change this value to replay the animation. */
  replayKey?: string | number
  className?: string
  style?: CSSProperties
  label?: string
}

const RESOLUTION = 360

/**
 * The Arlowe app icon painting itself in: a brush stroke (real footage, used
 * as a luminance mask) reveals the gradient, then Arlowe draws in, blinks,
 * and the leftover paint texture fades.
 *
 * The gradient underneath never moves. A canvas on top is a white curtain
 * whose opacity is the inverse luminance of the video's current frame: white
 * in the video shows the gradient, black leaves it white, greys give the
 * paint texture. Plays once per mount (or per replayKey). With reduced
 * motion, or if the video can't load or play within 5 s, it simply shows the
 * finished icon.
 *
 * From arlowe-barberry-react (a Next.js version). Timings: paint 0–1 s,
 * headband 1–1.7 s, earpads and eyes 1.61–2.1 s, blink 2.18–2.42 s, polish
 * 2.46–3.06 s. The mask is made from "Abstract brushstroke transition" by
 * Gam-Ol on Pixabay (Pixabay Content License).
 */
export function ArloweIntro({
  src = "/video/brush-mask-centered-120.mp4",
  size,
  zoom = 1,
  background = BARBERRY_GRADIENT,
  replayKey = 0,
  className,
  style,
  label = "Arlowe",
}: ArloweIntroProps) {
  const videoRef = useRef<HTMLVideoElement>(null)
  const canvasRef = useRef<HTMLCanvasElement>(null)
  const [phase, setPhase] = useState<Phase>("waiting")

  useEffect(() => {
    const video = videoRef.current
    const canvas = canvasRef.current
    if (!video || !canvas) return

    const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)")
    const ctx = canvas.getContext("2d", { willReadFrequently: true })
    if (!ctx || reducedMotion.matches) {
      setPhase("finished")
      return
    }

    let active = true
    let started = false
    let halted = false
    let animationFrame = 0
    let videoFrame = 0
    let timeout = 0
    const maskZoom = Number.isFinite(zoom) ? Math.max(1, zoom) : 1
    // requestVideoFrameCallback runs once per decoded video frame; browsers
    // without it fall back to requestAnimationFrame.
    const hasVideoFrames = "requestVideoFrameCallback" in video

    const cancelFrames = () => {
      cancelAnimationFrame(animationFrame)
      if (hasVideoFrames) video.cancelVideoFrameCallback(videoFrame)
    }

    // Draws the current video frame as the white curtain (see above).
    const draw = () => {
      if (!active || halted || video.readyState < 2) return
      const n = RESOLUTION
      const scale =
        (n / Math.min(video.videoWidth, video.videoHeight)) * maskZoom
      const w = video.videoWidth * scale
      const h = video.videoHeight * scale
      ctx.clearRect(0, 0, n, n)
      ctx.drawImage(video, (n - w) / 2, (n - h) / 2, w, h)
      const frame = ctx.getImageData(0, 0, n, n)
      const pixels = frame.data
      for (let i = 0; i < pixels.length; i += 4) {
        const luminance =
          0.2126 * pixels[i] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i + 2]
        pixels[i] = pixels[i + 1] = pixels[i + 2] = 255
        pixels[i + 3] = 255 - luminance
      }
      ctx.putImageData(frame, 0, 0)
    }

    const finishImmediately = () => {
      if (!active || halted) return
      halted = true
      window.clearTimeout(timeout)
      cancelFrames()
      video.pause()
      setPhase("finished")
    }

    const schedule = () => {
      if (!active || halted || video.ended || video.paused) return
      if (hasVideoFrames) {
        videoFrame = video.requestVideoFrameCallback(tick)
      } else {
        animationFrame = requestAnimationFrame(tick)
      }
    }

    const tick = () => {
      try {
        draw()
        schedule()
      } catch {
        // For example, an inaccessible cross-origin video.
        finishImmediately()
      }
    }

    const handleEnded = () => {
      if (!active || halted) return
      try {
        draw() // keep the textured final frame until CSS polishes it away
        halted = true
        cancelFrames()
        window.clearTimeout(timeout)
        setPhase("painted")
      } catch {
        finishImmediately()
      }
    }

    const stopped = () => !active || halted

    const begin = async () => {
      if (!active || started || halted) return
      started = true
      try {
        await video.play()
        // Read through a function: the component may have unmounted or
        // finished while play() was pending, which TypeScript can't see.
        if (stopped()) return
        draw()
        setPhase("painting")
        schedule()
      } catch {
        finishImmediately()
      }
    }

    const handleMotionChange = () => {
      if (reducedMotion.matches) finishImmediately()
    }

    setPhase("waiting")
    ctx.clearRect(0, 0, RESOLUTION, RESOLUTION)
    video.pause()
    video.muted = true
    video.currentTime = 0
    video.addEventListener("canplay", begin)
    video.addEventListener("ended", handleEnded)
    video.addEventListener("error", finishImmediately)
    reducedMotion.addEventListener("change", handleMotionChange)
    // The hero must stay usable even if the video can't load or play.
    timeout = window.setTimeout(finishImmediately, 5000)
    if (video.readyState >= 3) void begin()

    return () => {
      active = false
      window.clearTimeout(timeout)
      cancelFrames()
      video.pause()
      video.removeEventListener("canplay", begin)
      video.removeEventListener("ended", handleEnded)
      video.removeEventListener("error", finishImmediately)
      reducedMotion.removeEventListener("change", handleMotionChange)
    }
  }, [src, zoom, replayKey])

  return (
    <div
      role="img"
      aria-label={label}
      className={[styles.icon, className].filter(Boolean).join(" ")}
      data-phase={phase}
      style={{
        ...(size !== undefined && { width: size }),
        background,
        ...style,
      }}
    >
      <canvas
        ref={canvasRef}
        width={RESOLUTION}
        height={RESOLUTION}
        aria-hidden="true"
        className={styles.curtain}
      />
      <svg
        className={styles.character}
        viewBox="0 0 100 100"
        aria-hidden="true"
      >
        <g transform="translate(14 10) scale(3)">
          <g
            fill="none"
            stroke="currentColor"
            strokeWidth="1.9"
            strokeLinecap="round"
          >
            <path className={styles.stem} pathLength="1" d="M12 5.5V6" />
            <path
              className={styles.branch}
              pathLength="1"
              d="M12 6Q12 9 8 12Q5 14 5 18"
            />
            <path
              className={styles.branch}
              pathLength="1"
              d="M12 6Q12 9 16 12Q19 14 19 18"
            />
          </g>
          <rect
            className={styles.pad}
            x="3"
            y="15"
            width="4"
            height="6"
            rx="1.5"
          />
          <rect
            className={styles.pad}
            x="17"
            y="15"
            width="4"
            height="6"
            rx="1.5"
          />
          <circle className={styles.eye} cx="9.5" cy="16.5" r="1.1" />
          <circle className={styles.eye} cx="14.5" cy="16.5" r="1.1" />
        </g>
      </svg>
      <video
        key={src}
        ref={videoRef}
        src={src}
        muted
        playsInline
        preload="auto"
        crossOrigin="anonymous"
        className={styles.video}
        aria-hidden="true"
        tabIndex={-1}
      />
    </div>
  )
}
