export default function CheckoutLoading() {
  return (
    <div className="container mx-auto px-4 py-6 md:py-8 max-w-6xl space-y-6 animate-pulse">
      <div className="space-y-2">
        <div className="h-4 w-32 bg-slate-200 dark:bg-slate-800 rounded" />
        <div className="h-8 w-56 bg-slate-200 dark:bg-slate-800 rounded-lg" />
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-12 gap-6">
        <div className="lg:col-span-7 bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-6 space-y-4">
          <div className="h-6 w-44 bg-slate-200 dark:bg-slate-800 rounded" />
          <div className="h-11 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-11 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-24 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
        </div>

        <div className="lg:col-span-5 bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-6 space-y-4">
          <div className="h-6 w-36 bg-slate-200 dark:bg-slate-800 rounded" />
          <div className="h-16 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-16 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-12 bg-slate-200 dark:bg-slate-800 rounded-xl mt-4" />
        </div>
      </div>
    </div>
  )
}
