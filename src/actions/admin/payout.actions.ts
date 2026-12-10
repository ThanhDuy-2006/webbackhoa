'use server'

import { createClient } from '@/lib/supabase/server'
import { revalidatePath } from 'next/cache'

async function authenticateAdmin() {
  const supabase = await createClient()
  const { data: { user } } = await supabase.auth.getUser()
  if (!user) {
    throw new Error('Bạn cần đăng nhập để thực hiện thao tác này')
  }

  const { data: profile } = await supabase.from('profiles').select('role').eq('id', user.id).single()
  if (profile?.role !== 'admin') {
    throw new Error('Chỉ Admin mới có quyền duyệt yêu cầu rút tiền')
  }

  return { user, supabase }
}

export async function processSellerPayoutAction(
  withdrawalId: string,
  status: 'approved' | 'rejected',
  rejectionReason?: string
) {
  try {
    const { supabase } = await authenticateAdmin()

    const { error } = await supabase.rpc('process_seller_payout', {
      p_withdrawal_id: withdrawalId,
      p_action: status === 'approved' ? 'approve' : 'reject',
      p_rejection_reason: rejectionReason || null,
    })

    if (error) {
      throw new Error(error.message)
    }

    revalidatePath('/admin/settings/marketplace')
    return { success: true }
  } catch (err: unknown) {
    const error = err as Error
    return { success: false, error: error.message }
  }
}
