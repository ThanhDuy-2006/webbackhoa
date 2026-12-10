export default function LeaderboardLoading() {
  return (
    <div className="container py-8 max-w-6xl mx-auto px-4 md:px-6 space-y-6 animate-pulse">
      <div className="space-y-2 text-center max-w-md mx-auto">
        <div className="h-8 w-56 mx-auto bg-slate-200 dark:bg-slate-800 rounded-lg" />
        <div className="h-4 w-72 mx-auto bg-slate-100 dark:bg-slate-800/70 rounded" />
      </div>

      <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
        {[...Array(3)].map((_, i) => (
          <div key={i} className="h-36 bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-5" />
        ))}
      </div>

      <div className="bg-white dark:bg-slate-900 rounded-2xl border border-slate-100 dark:border-slate-800 p-5 space-y-3">
        {[...Array(6)].map((_, i) => (
          <div key={i} className="h-12 bg-slate-100 dark:bg-slate-800/60 rounded-xl" />
        ))}
      </div>
    </div>
  )
}
