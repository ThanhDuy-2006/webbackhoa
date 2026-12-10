import { SettingRepository } from '@/repositories/setting.repository'
import { GeneralSettingsFormData, generalSettingsSchema } from '@/schemas/setting.schema'
import { unstable_cache } from 'next/cache'
import { CACHE_TAGS } from '@/lib/cache-tags'

const getGeneralSettingsCached = unstable_cache(
  async () => {
    return await SettingRepository.getGeneralSettings()
  },
  ['general-settings-v1'],
  {
    tags: [CACHE_TAGS.SETTINGS],
    revalidate: 300,
  }
)

export const SettingService = {
  async getGeneralSettings() {
    return await getGeneralSettingsCached()
  },

  async updateGeneralSettings(data: GeneralSettingsFormData) {
    const validatedData = generalSettingsSchema.parse(data)
    return await SettingRepository.updateGeneralSettings(validatedData as any)
  }
}
