import { getCachedProfile, getCachedUser } from '@/lib/supabase/cached-auth'
import { NavbarClient } from './NavbarClient'

export async function Navbar() {
  const user = await getCachedUser()
  const profile = user ? await getCachedProfile(user.id) : null

  return <NavbarClient user={user} profile={profile} />
}
