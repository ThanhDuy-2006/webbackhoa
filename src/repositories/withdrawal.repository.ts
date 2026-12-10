import { createClient } from '@/lib/supabase/server'
import { WithdrawalRequest, WithdrawalFilter } from '@/types/withdrawal.type'

export const WithdrawalRepository = {
  async getWithdrawalRequests(filter?: WithdrawalFilter) {
    const supabase = await createClient()
    let query = supabase
      .from('withdrawal_requests')
      .select(`
        *,
        profiles:user_id(full_name, email)
      `, { count: 'exact' })
      .order('created_at', { ascending: false })

    if (filter?.status && filter.status !== 'all') {
      query = query.eq('status', filter.status)
    }

    if (filter?.userId) {
      query = query.eq('user_id', filter.userId)
    }

    if (filter?.search) {
      const s = filter.search.trim()
      query = query.or(`bank_name.ilike.%${s}%,account_number.ilike.%${s}%,account_name.ilike.%${s}%`)
    }

    if (filter?.page && filter?.limit) {
      const from = (filter.page - 1) * filter.limit
      const to = from + filter.limit - 1
      query = query.range(from, to)
    }

    const { data, error, count } = await query

    if (error) {
      console.error('Lỗi khi lấy danh sách yêu cầu rút tiền:', error)
      return { data: [], count: 0 }
    }

    return { 
      data: (data as any) as WithdrawalRequest[], 
      count: count || 0 
    }
  },

  async getUserWithdrawals(userId: string, limit = 50) {
    const supabase = await createClient()
    const { data, error } = await supabase
      .from('withdrawal_requests')
      .select('*')
      .eq('user_id', userId)
      .order('created_at', { ascending: false })
      .limit(limit)

    if (error) {
      console.error('Lỗi khi lấy lịch sử rút tiền người dùng:', error)
      return []
    }

    return (data as any) as WithdrawalRequest[]
  },

  async submitWithdrawal(data: {
    amount: number
    bank_name: string
    account_number: string
    account_name: string
  }) {
    const supabase = await createClient()

    const { data: rpcData, error: rpcError } = await supabase.rpc('request_wallet_withdrawal', {
      p_amount: data.amount,
      p_bank_name: data.bank_name,
      p_account_number: data.account_number,
      p_account_name: data.account_name
    })

    if (rpcError || !rpcData) {
      return {
        success: false,
        error: rpcError?.message || 'Không thể tạo yêu cầu rút tiền'
      }
    }

    return rpcData as { success: boolean; error?: string; withdrawal_id?: string; new_balance?: number }
  },

  async approveWithdrawal(withdrawalId: string, adminId: string, adminNote?: string) {
    const supabase = await createClient()

    const { data: rpcData, error: rpcError } = await supabase.rpc('approve_withdrawal_request', {
      p_withdrawal_id: withdrawalId,
      p_admin_id: adminId,
      p_admin_note: adminNote || null
    })

    if (rpcError || !rpcData) {
      return {
        success: false,
        error: rpcError?.message || 'Lỗi khi duyệt yêu cầu rút tiền'
      }
    }

    return rpcData as { success: boolean; error?: string }
  },

  async rejectWithdrawal(withdrawalId: string, adminId: string, adminNote: string) {
    const supabase = await createClient()

    const { data: rpcData, error: rpcError } = await supabase.rpc('reject_withdrawal_request', {
      p_withdrawal_id: withdrawalId,
      p_admin_id: adminId,
      p_admin_note: adminNote
    })

    if (rpcError || !rpcData) {
      return {
        success: false,
        error: rpcError?.message || 'Lỗi khi từ chối yêu cầu rút tiền'
      }
    }

    return rpcData as { success: boolean; error?: string }
  }
}
