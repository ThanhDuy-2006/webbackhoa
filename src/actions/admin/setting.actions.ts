'use server'

import { SettingService } from '@/services/setting.service'
import { GeneralSettingsFormData } from '@/schemas/setting.schema'
import { revalidatePath, revalidateTag } from 'next/cache'
import { assertAdmin } from '@/lib/supabase/auth-guard'
import { CACHE_TAGS } from '@/lib/cache-tags'

export async function updateGeneralSettingsAction(data: GeneralSettingsFormData) {
  try {
    await assertAdmin()
    await SettingService.updateGeneralSettings(data)
    revalidateTag(CACHE_TAGS.SETTINGS, 'max')
    revalidatePath('/')
    revalidatePath('/admin/settings')
    return { success: true }
  } catch (err: unknown) {
    const error = err as any;
    return { success: false, error: error?.message || 'Có lỗi xảy ra khi lưu cài đặt' }
  }
}
