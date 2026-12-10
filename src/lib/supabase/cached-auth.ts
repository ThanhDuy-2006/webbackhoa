import { cache } from 'react'
import type { User } from '@supabase/supabase-js'
import { createClient } from '@/lib/supabase/server'

/**
 * Per-request deduplicated user lookup using local cryptographic JWT verification (getClaims)
 * instead of a remote Auth HTTP round-trip on every navigation.
 */
export const getCachedUser = cache(async (): Promise<User | null> => {
  const supabase = await createClient()
  const { data: claimsData, error: claimsError } = await supabase.auth.getClaims()

  if (claimsError || !claimsData?.claims?.sub) {
    return null
  }

  const c = claimsData.claims as Record<string, any>
  return {
    id: String(c.sub),
    email: typeof c.email === 'string' ? c.email : undefined,
    phone: typeof c.phone === 'string' ? c.phone : '',
    aud: typeof c.aud === 'string' ? c.aud : 'authenticated',
    role: typeof c.role === 'string' ? c.role : 'authenticated',
    app_metadata: (c.app_metadata as Record<string, any>) || {},
    user_metadata: (c.user_metadata as Record<string, any>) || {},
    created_at: '',
  } as User
})

/**
 * Per-request deduplicated profile lookup via React.cache().
 */
export const getCachedProfile = cache(async (userId: string) => {
  const supabase = await createClient()
  const { data } = await supabase
    .from('profiles')
    .select('id, full_name, email, phone, avatar_url, role, balance, is_blocked, created_at, updated_at')
    .eq('id', userId)
    .single()
  return data
})
