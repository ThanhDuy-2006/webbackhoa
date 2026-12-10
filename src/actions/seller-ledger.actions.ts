'use server'

import { createClient } from '@/lib/supabase/server'
import { revalidatePath } from 'next/cache'

async function authenticateUser() {
  const supabase = await createClient()
  const { data: { user } } = await supabase.auth.getUser()
  if (!user) {
    throw new Error('Bạn cần đăng nhập để thực hiện thao tác này')
  }
  return { user, supabase }
}

export async function getSellerBalanceAction() {
  try {
    const { user, supabase } = await authenticateUser()

    const { data: wallet } = await supabase
      .from('seller_wallets')
      .select('*')
      .eq('seller_id', user.id)
      .single()

    const { data: transactions } = await supabase
      .from('seller_ledger_transactions')
      .select('*')
      .eq('seller_id', user.id)
      .order('created_at', { ascending: false })
      .limit(50)

    const { data: withdrawals } = await supabase
      .from('seller_withdrawals')
      .select('*')
      .eq('seller_id', user.id)
      .order('created_at', { ascending: false })
      .limit(20)

    return {
      success: true,
      wallet: wallet || { pending_balance: 0, available_balance: 0, reserved_balance: 0, withdrawn_balance: 0 },
      transactions: transactions || [],
      withdrawals: withdrawals || []
    }
  } catch (err: unknown) {
    const error = err as Error
    return { success: false, error: error.message }
  }
}

export async function requestWithdrawalAction(data: {
  amount: number
  bank_name: string
  account_number: string
  account_name: string
}) {
  try {
    const { supabase } = await authenticateUser()

    if (data.amount <= 0) {
      throw new Error('Số tiền rút phải lớn hơn 0')
    }

    if (!data.bank_name || !data.account_number || !data.account_name) {
      throw new Error('Vui lòng điền đầy đủ thông tin tài khoản ngân hàng')
    }

    const { error } = await supabase.rpc('request_seller_withdrawal', {
      p_amount: data.amount,
      p_bank_name: data.bank_name,
      p_account_number: data.account_number,
      p_account_name: data.account_name,
    })

    if (error) {
      throw new Error(error.message)
    }

    revalidatePath('/tai-khoan/doanh-thu')
    revalidatePath('/tai-khoan/rut-tien')
    return { success: true }
  } catch (err: unknown) {
    const error = err as Error
    return { success: false, error: error.message }
  }
}

export async function confirmBuyerOrderReceiptAction(sellerOrderId: string) {
  try {
    const { supabase } = await authenticateUser()

    const { error } = await supabase.rpc('complete_seller_order', {
      p_seller_order_id: sellerOrderId,
    })

    if (error) throw new Error(error.message)

    revalidatePath('/tai-khoan')
    revalidatePath('/tai-khoan/don-hang')
    revalidatePath('/tai-khoan/don-ban')
    revalidatePath('/tai-khoan/doanh-thu')
    revalidatePath('/tai-khoan/chia-tien')
    revalidatePath('/tai-khoan/lich-su-giao-dich')
    revalidatePath('/admin/orders')
    return { success: true }
  } catch (err: unknown) {
    const error = err as Error
    return { success: false, error: error.message }
  }
}
