export interface SplitSelectableUser {
  id: string
  full_name: string | null
  email: string
  role?: string | null
}

export interface SplitRecipientItem {
  user_id: string
  percentage?: number
  fixed_amount?: number
}

export function isAdminSplitUser(user: SplitSelectableUser): boolean {
  return user.role === 'admin'
}

export function filterSplitUsers<T extends SplitSelectableUser>(
  users: T[],
  hideAdmin: boolean
): T[] {
  if (!hideAdmin) return users
  return users.filter((u) => !isAdminSplitUser(u))
}

export function buildEqualPercentageAllocations(count: number): number[] {
  if (count <= 0) return []
  const base = Math.floor(100 / count)
  const remainder = 100 - base * count
  return Array.from({ length: count }, (_, idx) => (idx < remainder ? base + 1 : base))
}

export function selectAllSplitRecipients(
  visibleUsers: SplitSelectableUser[],
  method: 'equal' | 'percentage' | 'fixed',
  existing: SplitRecipientItem[]
): SplitRecipientItem[] {
  if (visibleUsers.length === 0) return []

  if (method === 'equal') {
    return visibleUsers.map((u) => ({ user_id: u.id }))
  }

  if (method === 'percentage') {
    const allocations = buildEqualPercentageAllocations(visibleUsers.length)
    return visibleUsers.map((u, idx) => ({
      user_id: u.id,
      percentage: allocations[idx],
    }))
  }

  // fixed: preserve existing fixed_amount if user was already selected
  const existingMap = new Map(existing.map((r) => [r.user_id, r]))
  return visibleUsers.map((u) => {
    const prev = existingMap.get(u.id)
    return {
      user_id: u.id,
      fixed_amount: prev?.fixed_amount,
    }
  })
}
