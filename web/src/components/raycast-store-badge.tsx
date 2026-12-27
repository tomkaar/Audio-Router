import { cn } from "@/lib/utils"

export function RaycastStoreBadge({ className }: { className?: string }) {
  return (
    <p
      className={cn(
        "inline-flex items-center gap-2 rounded-full bg-white/10 px-3 py-1 text-sm font-medium text-white/80 ring-1 ring-white/10",
        className
      )}
    >
      <span className="relative flex size-2 shrink-0" aria-hidden="true">
        <span className="absolute inline-flex size-full animate-ping rounded-full bg-rose-300 opacity-75 motion-reduce:hidden" />
        <span className="relative inline-flex size-2 rounded-full bg-rose-300" />
      </span>
      Coming soon to the Raycast Store
    </p>
  )
}
