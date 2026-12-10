import { createAdminClient } from '@/lib/supabase/admin'

const VN_TZ = 'Asia/Ho_Chi_Minh'
const vnDateFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: VN_TZ,
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
})

function toVnDateKey(dateInput: Date | string): string {
  const d = typeof dateInput === 'string' ? new Date(dateInput) : dateInput
  if (Number.isNaN(d.getTime())) return ''
  return vnDateFormatter.format(d)
}

export const DashboardRepository = {
  async getDashboardStats() {
    const last7Days = Array.from({ length: 7 }, (_, i) => {
      const d = new Date()
      d.setDate(d.getDate() - (6 - i))
      return {
        date: toVnDateKey(d),
        display: d.toLocaleDateString('vi-VN', { day: '2-digit', month: '2-digit', timeZone: VN_TZ }),
        revenue: 0,
      }
    })

    const defaultStats = {
      totalRevenue: 0,
      totalOrders: 0,
      totalCustomers: 0,
      monthlyTopup: 0,
      monthlyImportCost: 0,
      totalTransactions: 0,
      statusCounts: {
        completed: 0,
        shipping: 0,
        pending: 0,
        cancelled: 0,
      },
      pendingTopupsCount: 0,
      pendingWithdrawalsCount: 0,
      pendingOrdersCount: 0,
      revenueChart: last7Days,
      topProducts: [] as Array<{ id: string; name: string; image: string; sold: number }>,
    }

    try {
      const supabase = createAdminClient()
      const now = new Date()
      const startOfMonthMs = new Date(now.getFullYear(), now.getMonth(), 1).getTime()
      const startOfMonthIso = new Date(startOfMonthMs).toISOString()

      const [
        ordersRes,
        customersCountRes,
        orderItemsRes,
        approvedTopupsRes,
        monthlyImportsRes,
        pendingTopupsRes,
        pendingWithdrawalsRes,
      ] = await Promise.all([
        supabase.from('orders').select('status, payment_status, final_amount, created_at', { count: 'exact' }),
        supabase
          .from('profiles')
          .select('*', { count: 'exact', head: true })
          .eq('role', 'user')
          .not('email', 'ilike', '%@deleted.local'),
        supabase.from('order_items').select('product_id, quantity, products:product_id (name, image_url, images)'),
        supabase.from('topup_requests').select('amount, created_at').eq('status', 'approved'),
        supabase.from('inventory_logs').select('qty_before, qty_after, products:product_id(price)').eq('type', 'IMPORT').gte('created_at', startOfMonthIso),
        supabase.from('topup_requests').select('*', { count: 'exact', head: true }).eq('status', 'pending'),
        supabase.from('withdrawal_requests').select('*', { count: 'exact', head: true }).eq('status', 'pending'),
      ])

      const totalOrders =
        !ordersRes.error && typeof ordersRes.count === 'number'
          ? ordersRes.count
          : (ordersRes.data?.length || 0)

      const totalCustomers =
        !customersCountRes.error && typeof customersCountRes.count === 'number'
          ? customersCountRes.count
          : 0

      let totalRevenue = 0
      const statusCounts = {
        completed: 0,
        shipping: 0,
        pending: 0,
        cancelled: 0,
      }
      const chartByDate = new Map(last7Days.map((day) => [day.date, day]))

      if (!ordersRes.error && ordersRes.data) {
        for (const order of ordersRes.data) {
          const amount = Number(order.final_amount || 0)
          if (order.payment_status === 'paid') {
            totalRevenue += amount
            const dateKey = order.created_at ? toVnDateKey(order.created_at) : ''
            const dayData = chartByDate.get(dateKey)
            if (dayData) {
              dayData.revenue += amount
            }
          }

          const s = (order.status || '').toLowerCase()
          if (s === 'completed') statusCounts.completed++
          else if (s === 'shipping') statusCounts.shipping++
          else if (s === 'cancelled' || s === 'refunded') statusCounts.cancelled++
          else statusCounts.pending++
        }
      }

      // Top selling products
      let topProducts: Array<{ id: string; name: string; image: string; sold: number }> = []
      if (!orderItemsRes.error && orderItemsRes.data) {
        const productSales: Record<string, { id: string; name: string; image: string; sold: number }> = {}
        orderItemsRes.data.forEach((item: any) => {
          const pId = item.product_id
          if (!productSales[pId] && item.products) {
            const productData = Array.isArray(item.products) ? item.products[0] : item.products
            productSales[pId] = {
              id: pId,
              name: productData?.name || 'Sản phẩm',
              image: productData?.image_url || productData?.images?.[0] || 'https://placehold.co/100x100?text=SP',
              sold: 0,
            }
          }
          if (productSales[pId]) {
            productSales[pId].sold += Number(item.quantity || 1)
          }
        })
        topProducts = Object.values(productSales).sort((a, b) => b.sold - a.sold).slice(0, 4)
      }

      // Approved topups (all-time + current month in single pass)
      let monthlyTopup = 0
      let totalTopupAllTime = 0
      if (!approvedTopupsRes.error && approvedTopupsRes.data) {
        for (const row of approvedTopupsRes.data) {
          const amt = Number(row.amount || 0)
          totalTopupAllTime += amt
          if (row.created_at && new Date(row.created_at).getTime() >= startOfMonthMs) {
            monthlyTopup += amt
          }
        }
      }

      let monthlyImportCost = 0
      if (!monthlyImportsRes.error && monthlyImportsRes.data) {
        monthlyImportCost = monthlyImportsRes.data.reduce((acc: number, log: any) => {
          const qtyAdded = Math.max(0, (log.qty_after || 0) - (log.qty_before || 0))
          const prodData = Array.isArray(log.products) ? log.products[0] : log.products
          const prodPrice = prodData ? Number(prodData.price || 0) : 0
          return acc + qtyAdded * prodPrice
        }, 0)
      }

      const pendingTopupsCount = (!pendingTopupsRes.error && typeof pendingTopupsRes.count === 'number') ? pendingTopupsRes.count : 0
      const pendingWithdrawalsCount = (!pendingWithdrawalsRes.error && typeof pendingWithdrawalsRes.count === 'number') ? pendingWithdrawalsRes.count : 0
      const totalTransactions = totalRevenue + totalTopupAllTime

      return {
        totalRevenue,
        totalOrders,
        totalCustomers,
        monthlyTopup,
        monthlyImportCost,
        totalTransactions,
        statusCounts,
        pendingTopupsCount,
        pendingWithdrawalsCount,
        pendingOrdersCount: statusCounts.pending,
        revenueChart: last7Days,
        topProducts,
      }
    } catch (criticalErr) {
      console.error('Critical error in getDashboardStats:', criticalErr)
      return defaultStats
    }
  },

  async getRecentOrders() {
    try {
      const supabase = createAdminClient()
      const { data, error } = await supabase
        .from('orders')
        .select('*, profiles(full_name)')
        .order('created_at', { ascending: false })
        .limit(5)

      if (error || !data) {
        console.error('Error fetching recent orders:', error)
        return []
      }

      return data
    } catch (err) {
      console.error('Error in getRecentOrders:', err)
      return []
    }
  }
}
