'use client'

import { useState, useEffect } from 'react'
import Image from 'next/image'
import { Product } from '@/types/product.type'
import { Category } from '@/types/category.type'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select"
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@/components/ui/table'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from '@/components/ui/dialog'
import { Button } from '@/components/ui/button'
import { Pencil, Trash2, Plus, Search, Coins, X, Check, Camera } from 'lucide-react'
import { deleteProductAction, bulkDeleteProductsAction } from '@/actions/admin/product.actions'
import { executeDirectCostSplitAction } from '@/actions/admin/revenue-share.actions'
import { Checkbox } from '@/components/ui/checkbox'
import { toast } from 'sonner'
import { Input } from '@/components/ui/input'
import { useRouter } from 'next/navigation'
import Link from 'next/link'
import { formatCurrency } from '@/lib/utils'
import { ExpiryBadge } from '@/components/products/ExpiryBadge'
import {
  filterSplitUsers,
  isAdminSplitUser,
  selectAllSplitRecipients,
  type SplitRecipientItem,
  type SplitSelectableUser,
} from '@/lib/revenue-share-users'

type User = SplitSelectableUser

interface Props {
  initialProducts: Product[]
  totalCount: number
  currentPage: number
  searchTerm: string
  categories?: Category[]
  currentCategory?: string
  users?: User[]
}

function AdminProductRowImage({ src, alt }: { src: string; alt: string }) {
  const [imgSrc, setImgSrc] = useState(src)
  return (
    <Image
      src={imgSrc}
      alt={alt}
      width={40}
      height={40}
      className="w-10 h-10 object-cover rounded border bg-slate-50"
      onError={() => {
        setImgSrc('https://dummyimage.com/100x100/e2e8f0/64748b.png&text=Loi+Anh')
      }}
    />
  )
}

export function ProductList({ initialProducts, totalCount, currentPage, searchTerm, categories = [], currentCategory = '', users = [] }: Props) {
  const router = useRouter()
  const [products, setProducts] = useState(initialProducts)
  const [searchInput, setSearchInput] = useState(searchTerm)
  const [selectedCategory, setSelectedCategory] = useState(currentCategory)
  const [isDeleting, setIsDeleting] = useState<string | null>(null)
  
  // Revenue Share State
  const [shareProducts, setShareProducts] = useState<Product[]>([])
  const [shareMethod, setShareMethod] = useState<'equal' | 'percentage' | 'fixed'>('equal')
  const [shareRecipients, setShareRecipients] = useState<SplitRecipientItem[]>([])
  const [hideAdmin, setHideAdmin] = useState(true)
  const [shareLoading, setShareLoading] = useState(false)

  const visibleShareUsers = filterSplitUsers(users, hideAdmin)
  const adminShareCount = users.filter(isAdminSplitUser).length
  const allVisibleShareSelected =
    visibleShareUsers.length > 0 &&
    visibleShareUsers.every((u) => shareRecipients.some((r) => r.user_id === u.id))

  const handleToggleHideAdmin = () => {
    const next = !hideAdmin
    setHideAdmin(next)
    if (next) {
      const adminIds = new Set(users.filter(isAdminSplitUser).map((u) => u.id))
      setShareRecipients((prev) => prev.filter((r) => !adminIds.has(r.user_id)))
    }
  }

  const handleQuickToggleShareUser = (userId: string) => {
    const exists = shareRecipients.some((r) => r.user_id === userId)
    if (exists) {
      setShareRecipients((prev) => prev.filter((r) => r.user_id !== userId))
    } else {
      setShareRecipients((prev) => [
        ...prev,
        {
          user_id: userId,
          percentage:
            shareMethod === 'percentage'
              ? Math.round(100 / (prev.length + 1))
              : undefined,
          fixed_amount: undefined,
        },
      ])
    }
  }

  const handleSelectAllVisibleShareUsers = () => {
    if (allVisibleShareSelected) {
      setShareRecipients([])
    } else {
      setShareRecipients(
        selectAllSplitRecipients(visibleShareUsers, shareMethod, shareRecipients)
      )
    }
  }

  // Bulk Delete State
  const [selectedIds, setSelectedIds] = useState<string[]>([])
  const [isBulkDeleting, setIsBulkDeleting] = useState(false)

  useEffect(() => {
    setProducts(initialProducts)
  }, [initialProducts])

  const handleDelete = async (id: string) => {
    if (!confirm('Bạn có chắc chắn muốn xóa sản phẩm này?')) return
    
    setIsDeleting(id)
    const result = await deleteProductAction(id)
    setIsDeleting(null)
    
    if (result.success) {
      toast.success('Xóa sản phẩm thành công')
      setProducts(products.filter(p => p.id !== id))
    } else {
      toast.error(result.error)
    }
  }

  const handleSearch = (e: React.FormEvent) => {
    e.preventDefault()
    const searchParams = new URLSearchParams()
    if (searchInput) searchParams.set('search', searchInput)
    if (selectedCategory && selectedCategory !== 'all') searchParams.set('category', selectedCategory)
    router.push(`/admin/products?${searchParams.toString()}`)
  }

  const handleSelectAll = (checked: boolean) => {
    if (checked) {
      setSelectedIds(products.map(p => p.id))
    } else {
      setSelectedIds([])
    }
  }

  const handleSelectProduct = (id: string, checked: boolean) => {
    if (checked) {
      setSelectedIds(prev => [...prev, id])
    } else {
      setSelectedIds(prev => prev.filter(item => item !== id))
    }
  }

  const handleBulkDelete = async () => {
    if (selectedIds.length === 0) return
    if (!confirm(`Bạn có chắc chắn muốn xóa ${selectedIds.length} sản phẩm đã chọn?`)) return
    
    setIsBulkDeleting(true)
    const result = await bulkDeleteProductsAction(selectedIds)
    setIsBulkDeleting(false)
    
    if (result.success) {
      toast.success('Xóa danh sách sản phẩm thành công')
      setProducts(products.filter(p => !selectedIds.includes(p.id)))
      setSelectedIds([])
    } else {
      toast.error(result.error)
    }
  }

  const handleCategoryChange = (value: string | null) => {
    if (value === null) return;
    setSelectedCategory(value)
    const searchParams = new URLSearchParams()
    if (searchInput) searchParams.set('search', searchInput)
    if (value && value !== 'all') searchParams.set('category', value)
    router.push(`/admin/products?${searchParams.toString()}`)
  }

  const totalShareAmount = shareProducts.reduce((sum, p) => sum + (p.sale_price || p.price || 0), 0)

  const calculateAmount = (recipient: any) => {
    if (shareProducts.length === 0) return 0
    const base = totalShareAmount
    
    if (shareMethod === 'equal') {
      return shareRecipients.length > 0 ? Math.round(base / shareRecipients.length) : 0
    } else if (shareMethod === 'percentage') {
      return Math.round(base * ((recipient.percentage || 0) / 100))
    } else {
      return recipient.fixed_amount || 0
    }
  }

  const handleShareSubmit = async () => {
    if (shareProducts.length === 0) return
    if (shareRecipients.length === 0) return toast.error('Vui lòng chọn ít nhất một người nhận')
    
    if (shareMethod === 'percentage') {
      const totalPct = shareRecipients.reduce((sum, r) => sum + (r.percentage || 0), 0)
      if (Math.round(totalPct) !== 100) {
        return toast.error('Tổng tỷ lệ chia phải bằng đúng 100%')
      }
    } else if (shareMethod === 'fixed') {
      for (const r of shareRecipients) {
        if (!r.fixed_amount || r.fixed_amount <= 0) {
          return toast.error('Số tiền cố định của mỗi người nhận phải lớn hơn 0')
        }
      }
    }

    if (!confirm(`Bạn có chắc chắn muốn thực hiện giao dịch chia tiền (${formatCurrency(totalShareAmount)}) khấu trừ ví các thành viên ngay lập tức?`)) return

    setShareLoading(true)
    const res = await executeDirectCostSplitAction({
      products: shareProducts.map(p => ({
        product_id: p.id,
        amount: p.sale_price || p.price,
        quantity: 1,
        discount: 0
      })),
      sharing_method: shareMethod,
      recipients: shareRecipients.map(r => ({
        user_id: r.user_id,
        percentage: shareMethod === 'percentage' ? r.percentage : null,
        fixed_amount: shareMethod === 'fixed' ? r.fixed_amount : null
      }))
    })
    setShareLoading(false)

    if (res.success) {
      toast.success('Khấu trừ và chia tiền trực tiếp thành công!')
      setShareProducts([])
      setShareRecipients([])
      setSelectedIds([])
      router.refresh()
    } else {
      toast.error(res.error || 'Có lỗi xảy ra')
    }
  }

  return (
    <div className="space-y-4">
      <div className="flex flex-col sm:flex-row justify-between items-start sm:items-center gap-4">
        <div className="flex flex-col sm:flex-row gap-2 max-w-2xl w-full">
          <form onSubmit={handleSearch} className="flex gap-2 flex-1 sm:max-w-sm relative group">
            <Search className="absolute left-3 top-1/2 -translate-y-1/2 h-4 w-4 text-slate-400 group-focus-within:text-emerald-500 transition-colors" />
            <Input 
              placeholder="Tìm kiếm sản phẩm..." 
              value={searchInput}
              onChange={(e) => setSearchInput(e.target.value)}
              className="pl-9 rounded-xl border-slate-200 dark:border-slate-800 focus-visible:ring-emerald-500/30 focus-visible:border-emerald-500 bg-white dark:bg-slate-900 hover:border-emerald-300 transition-all shadow-2xs"
            />
            <Button type="submit" variant="secondary" className="rounded-xl bg-slate-100 dark:bg-slate-800 hover:bg-emerald-50 hover:text-emerald-700 text-slate-700 dark:text-slate-200 shadow-2xs border border-slate-200 dark:border-slate-700 transition-all cursor-pointer">
              Tìm
            </Button>
          </form>
          {categories.length > 0 && (
            <Select value={selectedCategory || 'all'} onValueChange={handleCategoryChange}>
              <SelectTrigger className="w-[200px] rounded-xl border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900 hover:border-emerald-300 focus:ring-emerald-500/30 focus:border-emerald-500 shadow-2xs transition-all">
                <SelectValue placeholder="Tất cả danh mục" />
              </SelectTrigger>
              <SelectContent className="rounded-xl border-slate-200 dark:border-slate-800 bg-white dark:bg-slate-900">
                <SelectItem value="all" className="rounded-lg focus:bg-emerald-50 dark:focus:bg-emerald-950/50 focus:text-emerald-700 dark:focus:text-emerald-300 cursor-pointer">Tất cả danh mục</SelectItem>
                {categories.map(c => (
                  <SelectItem key={c.id} value={c.id} className="rounded-lg focus:bg-emerald-50 dark:focus:bg-emerald-950/50 focus:text-emerald-700 dark:focus:text-emerald-300 cursor-pointer">{c.name}</SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
          {selectedIds.length > 0 && (
            <div className="flex items-center gap-2">
              <Button 
                variant="destructive" 
                onClick={handleBulkDelete} 
                disabled={isBulkDeleting}
                className="rounded-xl shadow-2xs transition-all cursor-pointer"
              >
                <Trash2 className="w-4 h-4 mr-2" />
                Xóa ({selectedIds.length})
              </Button>
              <Button 
                onClick={() => {
                  setShareProducts(products.filter(p => selectedIds.includes(p.id)))
                  setShareRecipients([])
                  setShareMethod('equal')
                }}
                className="rounded-xl shadow-2xs bg-amber-600 hover:bg-amber-700 text-white transition-all font-medium cursor-pointer"
              >
                <Coins className="w-4 h-4 mr-2" />
                Chia tiền ({selectedIds.length})
              </Button>
            </div>
          )}
        </div>
        <div className="space-x-2 flex flex-wrap items-center gap-2">
          <Link href="/admin/products/import?scan=true">
            <Button className="gap-2 bg-gradient-to-r from-amber-500 to-emerald-600 hover:from-amber-600 hover:to-emerald-700 text-white font-semibold shadow-2xs">
              <Camera className="w-4 h-4" />
              Quét hóa đơn AI
            </Button>
          </Link>
          <Link href="/admin/products/import">
            <Button variant="outline" className="text-emerald-600 dark:text-emerald-400 border-emerald-600/30 dark:border-emerald-600/50 hover:bg-emerald-50 dark:hover:bg-emerald-950/50">
              Nhập từ Excel
            </Button>
          </Link>
          <Link href="/admin/products/create">
            <Button className="bg-emerald-600 hover:bg-emerald-700 text-white">
              <Plus className="h-4 w-4 mr-2" />
              Thêm sản phẩm
            </Button>
          </Link>
        </div>
      </div>

      <div className="border border-slate-200/80 dark:border-slate-800 rounded-2xl bg-white dark:bg-slate-900 overflow-hidden shadow-2xs">
        <Table>
          <TableHeader>
            <TableRow className="bg-slate-50/70 dark:bg-slate-950/50 border-b border-slate-100 dark:border-slate-800">
              <TableHead className="w-[50px]">
                <Checkbox 
                  checked={products.length > 0 && selectedIds.length === products.length}
                  onCheckedChange={(checked) => handleSelectAll(checked as boolean)}
                />
              </TableHead>
              <TableHead>Hình ảnh</TableHead>
              <TableHead>Tên sản phẩm</TableHead>
              <TableHead>Danh mục</TableHead>
              <TableHead>Giá bán</TableHead>
              <TableHead>Tồn kho</TableHead>
              <TableHead>Trạng thái</TableHead>
              <TableHead className="text-right">Thao tác</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody className="divide-y divide-slate-100 dark:divide-slate-800">
            {products.length === 0 ? (
              <TableRow>
                <TableCell colSpan={8} className="text-center h-24 text-slate-400 dark:text-slate-500 text-xs">
                  Không tìm thấy sản phẩm nào.
                </TableCell>
              </TableRow>
            ) : (
              products.map((product) => {
                const totalVariantStock = product.variants && product.variants.length > 0
                  ? product.variants.reduce((sum, v) => sum + (v.stock || 0), 0)
                  : (product.stock ?? 0)
                const isOutOfStock = totalVariantStock <= 0

                return (
                <TableRow key={product.id} className="hover:bg-slate-50/50 dark:hover:bg-slate-800/50 transition-colors">
                  <TableCell>
                    <Checkbox 
                      checked={selectedIds.includes(product.id)}
                      onCheckedChange={(checked) => handleSelectProduct(product.id, checked as boolean)}
                    />
                  </TableCell>
                  <TableCell>
                    {product.image_url ? (
                      <AdminProductRowImage src={product.image_url} alt={product.name} />
                    ) : (
                      <div className="w-10 h-10 rounded-xl border border-slate-200 dark:border-slate-700 bg-slate-100 dark:bg-slate-800 flex items-center justify-center text-xs text-slate-400">Trống</div>
                    )}
                  </TableCell>
                  <TableCell className="max-w-[220px]">
                    <div className="font-bold text-slate-900 dark:text-slate-100 truncate text-sm" title={product.name}>
                      {product.name}
                    </div>
                    {product.expiry_date && (
                      <div className="mt-1">
                        <ExpiryBadge expiryDate={product.expiry_date} size="sm" />
                      </div>
                    )}
                  </TableCell>
                  <TableCell className="text-slate-500 dark:text-slate-400 text-xs">{product.category?.name || 'Không có'}</TableCell>
                  <TableCell>
                    {product.sale_price ? (
                      <div>
                        <div className="text-emerald-600 dark:text-emerald-400 font-bold font-mono text-sm">{formatCurrency(product.sale_price)}</div>
                        <div className="text-xs text-slate-400 line-through font-mono">{formatCurrency(product.price)}</div>
                      </div>
                    ) : (
                      <div className="font-bold font-mono text-slate-800 dark:text-slate-200 text-sm">{formatCurrency(product.price)}</div>
                    )}
                  </TableCell>
                  <TableCell>
                    {product.variants && product.variants.length > 0 ? (
                      <div>
                        <div className={`font-mono font-bold ${isOutOfStock ? 'text-rose-600 dark:text-rose-400' : 'text-slate-900 dark:text-slate-100'}`}>
                          {totalVariantStock} {isOutOfStock && <span className="text-xs font-semibold text-rose-500">(Hết)</span>}
                        </div>
                        <div className="text-xs text-slate-400">{product.variants.length} phân loại</div>
                      </div>
                    ) : (
                      <div className={`font-mono font-bold ${isOutOfStock ? 'text-rose-600 dark:text-rose-400' : 'text-slate-900 dark:text-slate-100'}`}>
                        {product.stock} {isOutOfStock && <span className="text-xs font-semibold text-rose-500">(Hết)</span>}
                      </div>
                    )}
                  </TableCell>
                  <TableCell>
                    {!product.is_active ? (
                      <span className="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-semibold bg-slate-100 dark:bg-slate-800 text-slate-600 dark:text-slate-300 border border-slate-200 dark:border-slate-700">
                        Đang ẩn
                      </span>
                    ) : isOutOfStock ? (
                      <span className="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-bold bg-rose-50 dark:bg-rose-950/50 text-rose-600 dark:text-rose-400 border border-rose-200 dark:border-rose-900" title="Sản phẩm đã hết hàng trong kho">
                        Hết hàng
                      </span>
                    ) : (
                      <span className="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-semibold bg-emerald-50 dark:bg-emerald-950/50 text-emerald-700 dark:text-emerald-400 border border-emerald-200 dark:border-emerald-800">
                        Đang bán
                      </span>
                    )}
                  </TableCell>
                  <TableCell className="text-right space-x-1.5">
                    <Button 
                      variant="outline" 
                      size="icon"
                      title="Chia tiền"
                      onClick={() => {
                        setShareProducts([product])
                        setShareRecipients([])
                        setShareMethod('equal')
                      }}
                      className="border-slate-200 dark:border-slate-800 text-amber-600 hover:text-amber-700 hover:bg-amber-50 dark:hover:bg-amber-950/50"
                    >
                      <Coins className="h-4 w-4" />
                    </Button>
                    <Link href={`/admin/products/${product.id}/edit`}>
                      <Button variant="outline" size="icon" title="Chỉnh sửa" className="border-slate-200 dark:border-slate-800 text-emerald-600 hover:text-emerald-700 hover:bg-emerald-50 dark:hover:bg-emerald-950/50">
                        <Pencil className="h-4 w-4" />
                      </Button>
                    </Link>
                    <Button 
                      variant="outline" 
                      size="icon" 
                      title="Xóa"
                      onClick={() => handleDelete(product.id)}
                      disabled={isDeleting === product.id}
                      className="border-slate-200 dark:border-slate-800 text-red-600 hover:text-red-700 hover:bg-rose-50 dark:hover:bg-rose-950/50"
                    >
                      <Trash2 className="h-4 w-4" />
                    </Button>
                  </TableCell>
                </TableRow>
                )
              })
            )}
          </TableBody>
        </Table>
      </div>

      {totalCount > 10 && (
        <div className="flex justify-end gap-2">
          <Button 
            variant="outline" 
            disabled={currentPage <= 1}
            onClick={() => router.push(`/admin/products?page=${currentPage - 1}${searchTerm ? `&search=${searchTerm}` : ''}`)}
          >
            Trước
          </Button>
          <Button 
            variant="outline" 
            disabled={currentPage * 10 >= totalCount}
            onClick={() => router.push(`/admin/products?page=${currentPage + 1}${searchTerm ? `&search=${searchTerm}` : ''}`)}
          >
            Sau
          </Button>
        </div>
      )}

      {/* Revenue Share Dialog */}
      <Dialog open={shareProducts.length > 0} onOpenChange={(open) => !open && setShareProducts([])}>
        <DialogContent className="sm:max-w-[650px] max-h-[90vh] overflow-y-auto">
          <DialogHeader>
            <DialogTitle className="flex items-center gap-2">
              <Coins className="h-5 w-5 text-orange-500" />
              Chia tiền khấu trừ trực tiếp {shareProducts.length > 1 ? `(${shareProducts.length} sản phẩm)` : ''}
            </DialogTitle>
          </DialogHeader>

          {shareProducts.length > 0 && (
            <div className="space-y-6 py-4">
              <div className="bg-slate-50 p-4 rounded-xl border border-slate-200">
                {shareProducts.length === 1 ? (
                  <div className="flex items-center justify-between">
                    <div>
                      <h4 className="font-medium text-slate-900">{shareProducts[0].name}</h4>
                      <p className="text-sm text-slate-500 mt-1">Giá bán: <span className="font-semibold text-emerald-600">{formatCurrency(shareProducts[0].sale_price || shareProducts[0].price)}</span></p>
                    </div>
                  </div>
                ) : (
                  <div className="space-y-2">
                    <div className="flex items-center justify-between pb-2 border-b border-slate-200">
                      <span className="font-semibold text-sm text-slate-700">{shareProducts.length} sản phẩm đã chọn:</span>
                      <span className="font-bold text-emerald-600 text-sm">Tổng: {formatCurrency(totalShareAmount)}</span>
                    </div>
                    <div className="max-h-36 overflow-y-auto divide-y divide-slate-100 text-xs text-slate-600 pr-1">
                      {shareProducts.map(p => (
                        <div key={p.id} className="py-1.5 flex items-center justify-between">
                          <span className="truncate pr-2 font-medium">{p.name}</span>
                          <span className="shrink-0 font-semibold">{formatCurrency(p.sale_price || p.price)}</span>
                        </div>
                      ))}
                    </div>
                  </div>
                )}
              </div>

              <div className="space-y-3">
                <label className="text-sm font-medium text-slate-700">Phương thức chia (Tổng: {formatCurrency(totalShareAmount)})</label>
                <div className="flex flex-wrap gap-4">
                  <label className="flex items-center gap-2 cursor-pointer">
                    <input type="radio" checked={shareMethod === 'equal'} onChange={() => setShareMethod('equal')} className="text-emerald-600 focus:ring-emerald-500" />
                    <span className="text-sm">Chia đều</span>
                  </label>
                  <label className="flex items-center gap-2 cursor-pointer">
                    <input type="radio" checked={shareMethod === 'percentage'} onChange={() => setShareMethod('percentage')} className="text-emerald-600 focus:ring-emerald-500" />
                    <span className="text-sm">Theo phần trăm (%)</span>
                  </label>
                  <label className="flex items-center gap-2 cursor-pointer">
                    <input type="radio" checked={shareMethod === 'fixed'} onChange={() => setShareMethod('fixed')} className="text-emerald-600 focus:ring-emerald-500" />
                    <span className="text-sm">Số tiền cố định (VNĐ)</span>
                  </label>
                </div>
              </div>

              <div className="space-y-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <label className="text-sm font-medium text-slate-700">
                    Người nhận tiền (Khấu trừ ví)
                  </label>
                  <div className="flex items-center gap-2">
                    <button
                      type="button"
                      onClick={handleSelectAllVisibleShareUsers}
                      disabled={visibleShareUsers.length === 0}
                      className={`px-2.5 py-1 rounded-lg text-xs font-semibold border transition-colors cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed ${
                        allVisibleShareSelected
                          ? 'bg-slate-100 text-slate-700 border-slate-200 hover:bg-slate-200'
                          : 'bg-emerald-50 text-emerald-700 border-emerald-200 hover:bg-emerald-100'
                      }`}
                    >
                      {allVisibleShareSelected ? 'Bỏ chọn hết' : 'Chọn tất cả'}
                    </button>

                    <button
                      type="button"
                      role="switch"
                      aria-checked={hideAdmin}
                      onClick={handleToggleHideAdmin}
                      className={`inline-flex items-center gap-2 px-2.5 py-1 rounded-lg text-xs font-semibold border transition-colors cursor-pointer ${
                        hideAdmin
                          ? 'bg-emerald-50 text-emerald-700 border-emerald-200'
                          : 'bg-slate-100 text-slate-600 border-slate-200 hover:bg-slate-200'
                      }`}
                      title={
                        adminShareCount > 0
                          ? `Hiện có ${adminShareCount} tài khoản Admin`
                          : 'Không có tài khoản Admin'
                      }
                    >
                      <span>Ẩn Admin</span>
                      <span
                        className={`relative inline-flex h-4 w-7 shrink-0 items-center rounded-full transition-colors ${
                          hideAdmin ? 'bg-emerald-600' : 'bg-slate-300'
                        }`}
                      >
                        <span
                          className={`inline-block h-3 w-3 transform rounded-full bg-white shadow transition-transform ${
                            hideAdmin ? 'translate-x-3.5' : 'translate-x-0.5'
                          }`}
                        />
                      </span>
                    </button>
                  </div>
                </div>

                {/* Quick-select user chips */}
                <div className="flex flex-wrap gap-2 p-3 rounded-xl bg-slate-50 border border-slate-200/80">
                  {visibleShareUsers.length === 0 ? (
                    <span className="text-xs text-slate-400">
                      Không có thành viên nào khả dụng.
                    </span>
                  ) : (
                    visibleShareUsers.map((u) => {
                      const isSelected = shareRecipients.some((r) => r.user_id === u.id)
                      const isAdmin = isAdminSplitUser(u)
                      return (
                        <button
                          key={u.id}
                          type="button"
                          onClick={() => handleQuickToggleShareUser(u.id)}
                          aria-pressed={isSelected}
                          className={`inline-flex items-center gap-1.5 px-3 py-1.5 rounded-full text-xs font-semibold border transition-all cursor-pointer ${
                            isSelected
                              ? 'bg-emerald-600 text-white border-emerald-600 shadow-2xs'
                              : 'bg-white text-slate-700 border-slate-200 hover:border-emerald-400 hover:text-emerald-700'
                          }`}
                        >
                          {isSelected ? (
                            <Check className="h-3.5 w-3.5 shrink-0" />
                          ) : (
                            <Plus className="h-3.5 w-3.5 shrink-0" />
                          )}
                          <span>{u.full_name || u.email}</span>
                          {isAdmin && (
                            <span
                              className={`text-[10px] px-1.5 py-0.5 rounded-full font-bold ${
                                isSelected
                                  ? 'bg-white/20 text-white'
                                  : 'bg-amber-100 text-amber-700'
                              }`}
                            >
                              Admin
                            </span>
                          )}
                        </button>
                      )
                    })
                  )}
                </div>
                
                {shareRecipients.map((recipient, idx) => {
                  const user = users.find(u => u.id === recipient.user_id)
                  const amount = calculateAmount(recipient)
                  
                  return (
                    <div key={recipient.user_id} className="flex items-center gap-3 bg-white p-3 rounded-xl border border-slate-200">
                      <div className="flex-1 font-medium text-sm">
                        {user?.full_name || user?.email}
                      </div>
                      
                      {amount > 0 && (
                        <div className="text-emerald-600 font-semibold text-sm">
                          -{formatCurrency(amount)}
                        </div>
                      )}
                      
                      {shareMethod === 'percentage' && (
                        <div className="flex items-center gap-2 w-32">
                          <Input 
                            type="text"
                            inputMode="numeric"
                            value={recipient.percentage ? String(recipient.percentage) : ''} 
                            onFocus={(e) => e.target.select()}
                            onChange={(e) => {
                              const raw = e.target.value.replace(/\D/g, '').replace(/^0+(?=\d)/, '')
                              const val = raw ? Math.min(100, parseInt(raw, 10)) : 0
                              const newRecipients = [...shareRecipients]
                              newRecipients[idx].percentage = val
                              setShareRecipients(newRecipients)
                            }}
                            className="h-9 rounded-lg"
                            placeholder="0"
                          />
                          <span className="text-sm text-slate-500">%</span>
                        </div>
                      )}

                      {shareMethod === 'fixed' && (
                        <div className="flex items-center gap-2 w-40">
                          <Input 
                            type="text"
                            inputMode="numeric"
                            value={recipient.fixed_amount ? String(recipient.fixed_amount).replace(/\B(?=(\d{3})+(?!\d))/g, ".") : ''} 
                            onFocus={(e) => e.target.select()}
                            onChange={(e) => {
                              const raw = e.target.value.replace(/\D/g, '').replace(/^0+(?=\d)/, '')
                              const val = raw ? parseInt(raw, 10) : 0
                              const newRecipients = [...shareRecipients]
                              newRecipients[idx].fixed_amount = val
                              setShareRecipients(newRecipients)
                            }}
                            className="h-9 rounded-lg"
                            placeholder="0"
                          />
                        </div>
                      )}

                      <Button 
                        variant="ghost" 
                        size="icon" 
                        className="h-8 w-8 text-slate-400 hover:text-red-500 hover:bg-red-50 rounded-lg"
                        onClick={() => {
                          const newRecipients = [...shareRecipients]
                          newRecipients.splice(idx, 1)
                          setShareRecipients(newRecipients)
                        }}
                      >
                        <X className="h-4 w-4" />
                      </Button>
                    </div>
                  )
                })}
              </div>
            </div>
          )}

          <DialogFooter>
            <Button variant="outline" onClick={() => setShareProducts([])} className="rounded-xl">Hủy</Button>
            <Button onClick={handleShareSubmit} disabled={shareLoading || shareRecipients.length === 0} className="rounded-xl bg-orange-500 hover:bg-orange-600 text-white">
              {shareLoading ? 'Đang xử lý...' : 'Xác nhận chia tiền'}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  )
}
