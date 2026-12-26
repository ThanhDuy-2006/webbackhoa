import { createAdminClient } from '@/lib/supabase/admin'
import { RevenueShareClient } from '@/features/admin/revenue-share/components/RevenueShareClient'

export const revalidate = 0

export default async function AdminRevenueSharePage() {
  const supabase = createAdminClient()

  const [
    { data: products },
    { data: categories },
    { data: variants },
    { data: users },
  ] = await Promise.all([
    supabase
      .from('products')
      .select('id, name, price, category_id')
      .is('deleted_at', null)
      .order('name', { ascending: true }),
    supabase
      .from('categories')
      .select('id, name')
      .eq('is_active', true)
      .is('deleted_at', null)
      .order('name', { ascending: true }),
    supabase
      .from('product_variants')
      .select('id, name, price, product_id')
      .eq('is_active', true)
      .order('name', { ascending: true }),
    supabase
      .from('profiles')
      .select('id, full_name, email, role')
      .not('email', 'ilike', '%@deleted.local')
      .order('full_name', { ascending: true }),
  ])

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-bold tracking-tight text-slate-900">Chia tiền sản phẩm</h1>
        <p className="text-slate-500 mt-1">Phân chia chi phí sản phẩm trực tiếp và khấu trừ số dư ví thành viên.</p>
      </div>

      <RevenueShareClient
        products={products || []}
        categories={categories || []}
        variants={variants || []}
        users={users || []}
      />
    </div>
  )
}
