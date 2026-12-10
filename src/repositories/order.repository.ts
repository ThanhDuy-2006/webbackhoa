import { createClient } from '@/lib/supabase/server'
import { Order, OrderFilter } from '@/types/order.type'

export const OrderRepository = {
  async getOrders(filter?: OrderFilter) {
    const supabase = await createClient()
    let query = supabase
      .from('orders')
      .select(`
        *,
        profiles:user_id(full_name, email),
        order_items(*)
      `, { count: 'exact' })
      .order('created_at', { ascending: false })

    if (filter?.status && filter.status !== 'all') {
      query = query.eq('status', filter.status)
    }

    if (filter?.userId) {
      query = query.eq('user_id', filter.userId)
    }

    if (filter?.search) {
      query = query.or(`order_code.ilike.%${filter.search}%,receiver_name.ilike.%${filter.search}%,receiver_phone.ilike.%${filter.search}%`)
    }

    if (filter?.page && filter?.limit) {
      const from = (filter.page - 1) * filter.limit
      const to = from + filter.limit - 1
      query = query.range(from, to)
    }

    const { data, error, count } = await query

    if (error) {
      console.error('Lỗi khi lấy danh sách đơn hàng:', error)
      return { data: [], count: 0 }
    }

    return { 
      data: (data as any) as Order[], 
      count: count || 0 
    }
  },

  async getOrderById(id: string) {
    const supabase = await createClient()
    const { data, error } = await supabase
      .from('orders')
      .select(`
        *,
        profiles:user_id(full_name, email),
        order_items(*)
      `)
      .eq('id', id)
      .single()

    if (error) {
      console.error('Lỗi khi lấy chi tiết đơn hàng:', error)
      return null
    }

    return (data as any) as Order
  },

  async updateOrderStatus(id: string, status: string) {
    const supabase = await createClient()

    if (status === 'cancelled' || status === 'refunded') {
      const { data: rpcRes, error: rpcError } = await supabase.rpc('cancel_and_refund_order', {
        p_order_id: id,
        p_new_status: status,
      })

      if (rpcError) {
        console.error('Lỗi khi chạy RPC hoàn/hủy đơn hàng:', rpcError)
        return { success: false, error: rpcError.message }
      }

      if (rpcRes && rpcRes.success === false) {
        return { success: false, error: rpcRes.error || 'Không thể hủy hoặc hoàn tiền đơn hàng' }
      }

      const updated = await this.getOrderById(id)
      return { success: true, data: updated as Order }
    }

    const { data, error } = await supabase
      .from('orders')
      .update({ status, updated_at: new Date().toISOString() })
      .eq('id', id)
      .select()
      .single()

    if (error) {
      console.error('Lỗi khi cập nhật trạng thái đơn hàng:', error)
      return { success: false, error: error.message }
    }

    // Trigger Revenue Sharing RPC transactions on completion
    if (status === 'completed') {
      const { data: rpcRes, error: rpcError } = await supabase.rpc('process_order_revenue_sharing', { p_order_id: id })
      if (rpcError) {
        console.error('Lỗi khi chạy RPC chia tiền sản phẩm:', rpcError)
      } else if (rpcRes && rpcRes.success === false) {
        console.error('Lỗi chia tiền sản phẩm:', rpcRes.error)
      }
    }

    return { success: true, data: (data as any) as Order }
  }
}
