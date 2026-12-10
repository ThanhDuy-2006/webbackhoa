'use client'

import { useEffect, useRef } from 'react'
import { useRouter } from 'next/navigation'

const REFRESH_COOLDOWN_MS = 90_000

export function RefreshOnFocus() {
  const router = useRouter()
  const lastRefreshRef = useRef<number>(Date.now())

  useEffect(() => {
    const onVisibilityChange = () => {
      if (document.visibilityState !== 'visible') return
      const now = Date.now()
      if (now - lastRefreshRef.current >= REFRESH_COOLDOWN_MS) {
        lastRefreshRef.current = now
        router.refresh()
      }
    }

    document.addEventListener('visibilitychange', onVisibilityChange)

    return () => {
      document.removeEventListener('visibilitychange', onVisibilityChange)
    }
  }, [router])

  return null
}
