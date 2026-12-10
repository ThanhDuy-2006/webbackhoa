import { createClient } from '@/lib/supabase/server'
import { createAdminClient } from '@/lib/supabase/admin'
import { LeaderboardEntry } from '@/types/leaderboard.type'

export class LeaderboardRepository {
  private static async getDeletedUserIds(): Promise<Set<string>> {
    try {
      const adminClient = createAdminClient()
      const { data } = await adminClient
        .from('profiles')
        .select('id')
        .ilike('email', '%@deleted.local')
      return new Set((data || []).map((row) => row.id))
    } catch {
      return new Set()
    }
  }

  static async getTopupLeaderboard(month: number, year: number, limit: number = 20): Promise<LeaderboardEntry[]> {
    const supabase = await createClient()
    const [{ data, error }, deletedIds] = await Promise.all([
      supabase.rpc('get_topup_leaderboard', {
        p_month: month,
        p_year: year,
        p_limit: limit + 10,
      }),
      this.getDeletedUserIds(),
    ])

    if (error) {
      console.error('Error fetching topup leaderboard:', error)
      return []
    }

    return ((data || []) as LeaderboardEntry[])
      .filter((entry) => !deletedIds.has(entry.user_id))
      .slice(0, limit)
      .map((entry, idx) => ({ ...entry, rank: idx + 1 }))
  }

  static async getMyTopupRank(month: number, year: number): Promise<LeaderboardEntry | null> {
    const supabase = await createClient()
    const { data, error } = await supabase.rpc('get_my_topup_rank', {
      p_month: month,
      p_year: year
    })

    if (error || !data || data.length === 0) {
      return null
    }

    return data[0] as LeaderboardEntry
  }

  static async getConsumptionLeaderboard(month: number, year: number, limit: number = 20): Promise<LeaderboardEntry[]> {
    const supabase = await createClient()
    const [{ data, error }, deletedIds] = await Promise.all([
      supabase.rpc('get_consumption_leaderboard', {
        p_month: month,
        p_year: year,
        p_limit: limit + 10,
      }),
      this.getDeletedUserIds(),
    ])

    if (error) {
      console.error('Error fetching consumption leaderboard:', error)
      return []
    }

    return ((data || []) as LeaderboardEntry[])
      .filter((entry) => !deletedIds.has(entry.user_id))
      .slice(0, limit)
      .map((entry, idx) => ({ ...entry, rank: idx + 1 }))
  }

  static async getMyConsumptionRank(month: number, year: number): Promise<LeaderboardEntry | null> {
    const supabase = await createClient()
    const { data, error } = await supabase.rpc('get_my_consumption_rank', {
      p_month: month,
      p_year: year
    })

    if (error || !data || data.length === 0) {
      return null
    }

    return data[0] as LeaderboardEntry
  }
}
