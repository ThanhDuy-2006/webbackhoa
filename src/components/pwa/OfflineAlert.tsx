'use client'

import { useState, useEffect, useRef } from 'react'
import { WifiOff, Wifi } from 'lucide-react'

export function OfflineAlert() {
  const [isOffline, setIsOffline] = useState(false)
  const [showOnlineAlert, setShowOnlineAlert] = useState(false)
  const onlineTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null)

  useEffect(() => {
    if (typeof window === 'undefined') return

    const clearOnlineTimer = () => {
      if (onlineTimerRef.current) {
        clearTimeout(onlineTimerRef.current)
        onlineTimerRef.current = null
      }
    }

    const handleOnline = () => {
      clearOnlineTimer()
      setIsOffline(false)
      setShowOnlineAlert(true)
      onlineTimerRef.current = setTimeout(() => {
        setShowOnlineAlert(false)
        onlineTimerRef.current = null
      }, 3000)
    }

    const handleOffline = () => {
      clearOnlineTimer()
      setIsOffline(true)
      setShowOnlineAlert(false)
    }

    window.addEventListener('online', handleOnline)
    window.addEventListener('offline', handleOffline)

    // Set initial state
    setIsOffline(!navigator.onLine)

    return () => {
      clearOnlineTimer()
      window.removeEventListener('online', handleOnline)
      window.removeEventListener('offline', handleOffline)
    }
  }, [])

  return (
    <>
      {isOffline && (
        <div className="fixed top-0 left-0 right-0 z-50 bg-red-600 text-white py-2 px-4 flex items-center justify-center gap-2 text-xs font-bold shadow-md animate-in slide-in-from-top duration-200">
          <WifiOff className="h-4 w-4 animate-pulse" />
          <span>Bạn đang ngoại tuyến. Đang chạy ở chế độ offline.</span>
        </div>
      )}

      {showOnlineAlert && (
        <div className="fixed top-0 left-0 right-0 z-50 bg-emerald-600 text-white py-2 px-4 flex items-center justify-center gap-2 text-xs font-bold shadow-md animate-in slide-in-from-top duration-200">
          <Wifi className="h-4 w-4" />
          <span>Đã khôi phục kết nối Internet!</span>
        </div>
      )}
    </>
  )
}
