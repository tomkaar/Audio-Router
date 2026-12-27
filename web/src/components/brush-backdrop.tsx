import { useEffect, useRef } from "react"

import { cn } from "@/lib/utils"

/**
 * A very faint brush-stroke texture behind a themed surface: the hero's text,
 * the Audio routing card and the FAQ. Put it first inside an element with
 * `relative`, and give the content after it `relative` too, so it sits on top.
 *
 * It paints once, when at least a quarter of it is on screen, so the sections
 * further down paint as they scroll into view rather than out of sight.
 *
 * brush.mp4 is white strokes painting over black, from the top down. It is
 * trimmed to 2.8s, so it stops with the top part painted and the bottom still
 * black, and the video then rests on that last frame.
 *
 * How it turns into faint berry strokes on white:
 * 1. invert(1) makes the black white and the strokes black.
 * 2. mix-blend-screen over the berry layer keeps white as white and turns
 *    black into berry. isolate keeps that blend inside this layer.
 * 3. The whole layer is drawn at a few percent opacity over the white page.
 *
 * The first frame is all black, so before the video plays (or if it never
 * loads) the layer is plain white and invisible.
 * In dark mode the uninverted video is screened over the surface, so its
 * black background vanishes and the strokes give a faint highlight.
 */
export function BrushBackdrop({ className }: { className?: string }) {
  const videoRef = useRef<HTMLVideoElement>(null)

  useEffect(() => {
    const video = videoRef.current
    if (!video) return

    // Reduced motion: no painting, show the finished texture right away.
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      const showLastFrame = () => {
        video.currentTime = video.duration
      }
      if (video.readyState >= HTMLMediaElement.HAVE_METADATA) showLastFrame()
      else
        video.addEventListener("loadedmetadata", showLastFrame, { once: true })
      return () => video.removeEventListener("loadedmetadata", showLastFrame)
    }

    // Set in code as well: React doesn't always put `muted` on the element,
    // and browsers only autoplay muted video.
    video.muted = true
    const observer = new IntersectionObserver(
      ([entry]) => {
        if (!entry.isIntersecting) return
        observer.disconnect()
        video.play().catch(() => {
          // Autoplay blocked (e.g. Low Power Mode on iOS): the layer stays
          // white.
        })
      },
      { threshold: 0.25 }
    )
    observer.observe(video)
    return () => observer.disconnect()
  }, [])

  return (
    <div
      aria-hidden="true"
      className={cn(
        "pointer-events-none absolute inset-0 isolate overflow-hidden bg-[#9B354C] opacity-[0.04] dark:bg-black dark:opacity-[0.02] dark:mix-blend-screen",
        className
      )}
    >
      <video
        ref={videoRef}
        src="/video/brush.mp4"
        muted
        playsInline
        preload="auto"
        className="size-full object-cover mix-blend-screen invert dark:invert-0"
      />
    </div>
  )
}
