'use client'

import { ReactNode } from 'react'
import { cn } from '@/lib/utils'

export function PageTransition({ children, className }: { children: ReactNode; className?: string }) {
  return (
    <div className={cn('animate-in fade-in duration-150', className)}>
      {children}
    </div>
  )
}
