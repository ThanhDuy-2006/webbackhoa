export default function AccountLoading() {
  return (
    <div className="space-y-6 animate-pulse">
      <div className="space-y-2">
        <div className="h-8 w-56 bg-slate-200 dark:bg-slate-800 rounded-lg" />
        <div className="h-4 w-80 max-w-full bg-slate-100 dark:bg-slate-800/70 rounded" />
      </div>

      <div className="bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-6 space-y-4">
        <div className="h-6 w-40 bg-slate-200 dark:bg-slate-800 rounded" />
        <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div className="h-14 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-14 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-14 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
          <div className="h-14 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
        </div>
      </div>

      <div className="bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-6 space-y-3">
        {[...Array(4)].map((_, i) => (
          <div key={i} className="h-12 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
        ))}
      </div>
    </div>
  )
}
