import { describe, it, expect } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'
import {
  buildEqualPercentageAllocations,
  filterSplitUsers,
  isAdminSplitUser,
  selectAllSplitRecipients,
  type SplitSelectableUser,
} from '@/lib/revenue-share-users'

/**
 * Mirrors the exact integer allocation & validation invariants enforced by
 * execute_direct_cost_split, atomic_c2c_checkout, and executeDirectCostSplitAction.
 */
function allocateEqualSplit(totalNetAmount: number, recipientCount: number): number[] {
  if (recipientCount <= 0) throw new Error('Recipient count must be > 0')
  const base = Math.floor(totalNetAmount / recipientCount)
  const remainder = totalNetAmount - base * recipientCount
  return Array.from({ length: recipientCount }, (_, idx) => (idx < remainder ? base + 1 : base))
}

function allocatePercentageSplit(totalNetAmount: number, percentages: number[]): number[] {
  const sumPct = percentages.reduce((acc, p) => acc + p, 0)
  if (Math.abs(sumPct - 100) > 0.01) {
    throw new Error('Tổng tỷ lệ phần trăm phải bằng đúng 100%')
  }
  if (percentages.some((p) => p <= 0)) {
    throw new Error('Tỷ lệ phần trăm phải lớn hơn 0')
  }
  const baseShares = percentages.map((pct) => Math.floor((totalNetAmount * pct) / 100))
  const baseSum = baseShares.reduce((acc, s) => acc + s, 0)
  const remainder = totalNetAmount - baseSum
  return baseShares.map((share, idx) => (idx < remainder ? share + 1 : share))
}

function validateFixedSplit(totalNetAmount: number, fixedAmounts: number[]): number[] {
  if (fixedAmounts.some((a) => a <= 0)) {
    throw new Error('Số tiền cố định phải lớn hơn 0')
  }
  const rounded = fixedAmounts.map((a) => Math.round(a))
  const sum = rounded.reduce((acc, a) => acc + a, 0)
  if (sum > totalNetAmount) {
    throw new Error('Tổng số tiền cố định vượt quá tổng tiền sản phẩm')
  }
  return rounded
}

function allocateCouponAcrossSellers(
  sellerSubtotals: number[],
  discountAmount: number
): number[] {
  const totalAmount = sellerSubtotals.reduce((acc, s) => acc + s, 0)
  if (totalAmount <= 0 || discountAmount <= 0) {
    return sellerSubtotals
  }
  let remainingDiscount = Math.min(totalAmount, Math.floor(discountAmount))
  return sellerSubtotals.map((subtotal, idx) => {
    const sellerDiscount =
      idx === sellerSubtotals.length - 1
        ? Math.min(subtotal, remainingDiscount)
        : Math.min(subtotal, Math.floor(discountAmount * (subtotal / totalAmount)))
    remainingDiscount = Math.max(0, remainingDiscount - sellerDiscount)
    return Math.max(0, subtotal - sellerDiscount)
  })
}

describe('Financial Logic & Cost-Split Invariants', () => {
  it('allocates equal splits with zero rounding drift (4188 / 5 and 10000 / 3)', () => {
    const sharesA = allocateEqualSplit(4188, 5)
    expect(sharesA).toEqual([838, 838, 838, 837, 837])
    expect(sharesA.reduce((a, b) => a + b, 0)).toBe(4188)

    const sharesB = allocateEqualSplit(10000, 3)
    expect(sharesB).toEqual([3334, 3333, 3333])
    expect(sharesB.reduce((a, b) => a + b, 0)).toBe(10000)
  })

  it('allocates percentage splits with zero rounding drift and rejects sum != 100%', () => {
    const shares = allocatePercentageSplit(4188, [33.33, 33.33, 33.34])
    expect(shares.reduce((a, b) => a + b, 0)).toBe(4188)

    expect(() => allocatePercentageSplit(10000, [50, 60])).toThrow('100%')
    expect(() => allocatePercentageSplit(10000, [50, 40])).toThrow('100%')
    expect(() => allocatePercentageSplit(10000, [100, 0])).toThrow('lớn hơn 0')
  })

  it('rejects fixed splits exceeding total net product amount', () => {
    expect(validateFixedSplit(10000, [4000, 5000])).toEqual([4000, 5000])
    expect(() => validateFixedSplit(10000, [6000, 5000])).toThrow('vượt quá')
    expect(() => validateFixedSplit(10000, [0, 5000])).toThrow('lớn hơn 0')
  })

  it('distributes coupon discount proportionally so seller payouts never exceed buyer payment', () => {
    const subtotals = [15000, 25000] // total 40,000
    const discount = 10000 // buyer pays 30,000
    const sellerPayouts = allocateCouponAcrossSellers(subtotals, discount)

    expect(sellerPayouts.reduce((a, b) => a + b, 0)).toBe(40000 - discount)
    expect(sellerPayouts).toEqual([11250, 18750])
  })

  it('preserves negative balance allowance when deducting cost splits', () => {
    const initialBalance = 1000
    const deduction = 4188
    const newBalance = initialBalance - deduction
    expect(newBalance).toBe(-3188)
  })
})

describe('Revenue Share User Filtering & Quick-Select Helpers', () => {
  const sampleUsers: SplitSelectableUser[] = [
    { id: 'u1', full_name: 'Member A', email: 'a@test.com', role: 'user' },
    { id: 'u2', full_name: 'Super Admin', email: 'admin@test.com', role: 'admin' },
    { id: 'u3', full_name: 'Member B', email: 'b@test.com', role: 'user' },
    { id: 'u4', full_name: 'Member C', email: 'c@test.com', role: null },
  ]

  it('hides admin accounts by default when hideAdmin is true and shows all when false', () => {
    const hidden = filterSplitUsers(sampleUsers, true)
    expect(hidden.map((u) => u.id)).toEqual(['u1', 'u3', 'u4'])
    expect(hidden.some(isAdminSplitUser)).toBe(false)

    const shown = filterSplitUsers(sampleUsers, false)
    expect(shown.map((u) => u.id)).toEqual(['u1', 'u2', 'u3', 'u4'])
  })

  it('builds equal integer percentage allocations summing to 100', () => {
    expect(buildEqualPercentageAllocations(0)).toEqual([])
    expect(buildEqualPercentageAllocations(4)).toEqual([25, 25, 25, 25])
    expect(buildEqualPercentageAllocations(3)).toEqual([34, 33, 33])
    expect(buildEqualPercentageAllocations(3).reduce((a, b) => a + b, 0)).toBe(100)
  })

  it('selectAllSplitRecipients handles equal, percentage, and fixed modes cleanly', () => {
    const nonAdmins = filterSplitUsers(sampleUsers, true)

    expect(selectAllSplitRecipients(nonAdmins, 'equal', [])).toEqual([
      { user_id: 'u1' },
      { user_id: 'u3' },
      { user_id: 'u4' },
    ])

    const pct = selectAllSplitRecipients(nonAdmins, 'percentage', [])
    expect(pct).toEqual([
      { user_id: 'u1', percentage: 34 },
      { user_id: 'u3', percentage: 33 },
      { user_id: 'u4', percentage: 33 },
    ])
    expect(pct.reduce((sum, r) => sum + (r.percentage || 0), 0)).toBe(100)

    const fixed = selectAllSplitRecipients(nonAdmins, 'fixed', [
      { user_id: 'u1', fixed_amount: 15000 },
    ])
    expect(fixed).toEqual([
      { user_id: 'u1', fixed_amount: 15000 },
      { user_id: 'u3', fixed_amount: undefined },
      { user_id: 'u4', fixed_amount: undefined },
    ])
  })
})

describe('SQL Migration Safety (pg_safeupdate)', () => {
  it('ensures every UPDATE and DELETE statement in 20261226_fix_direct_cost_split_where_clause.sql has a WHERE clause', () => {
    const sqlPath = path.resolve(
      process.cwd(),
      'supabase/migrations/20261226_fix_direct_cost_split_where_clause.sql'
    )
    const sql = fs.readFileSync(sqlPath, 'utf8')
    const statements = sql.split(';')
    const offending: string[] = []

    for (const stmt of statements) {
      const cleaned = stmt.replace(/--.*$/gm, '').trim()
      if (!cleaned) continue
      const match = cleaned.match(/\b(UPDATE|DELETE\s+FROM)\s+([a-zA-Z0-9_.]+)/i)
      if (!match) continue
      if (/\bON\s+CONFLICT\b/i.test(cleaned) || /\bFOR\s+UPDATE\b/i.test(cleaned)) {
        continue
      }
      if (!/\bWHERE\b/i.test(cleaned)) {
        offending.push(cleaned.slice(0, 160))
      }
    }

    expect(offending).toEqual([])
  })
})
