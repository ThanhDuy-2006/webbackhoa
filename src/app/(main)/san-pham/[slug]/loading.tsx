export default function ProductDetailLoading() {
  return (
    <div className="container mx-auto px-4 py-8 animate-pulse">
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-8 max-w-6xl mx-auto">
        <div className="aspect-square bg-slate-200/80 dark:bg-slate-800 rounded-3xl" />

        <div className="space-y-5 py-2">
          <div className="h-5 w-28 bg-slate-200 dark:bg-slate-800 rounded-full" />
          <div className="h-9 w-3/4 bg-slate-200 dark:bg-slate-800 rounded-xl" />
          <div className="h-8 w-40 bg-emerald-100 dark:bg-emerald-950/50 rounded-xl" />
          <div className="space-y-2 pt-2">
            <div className="h-4 w-full bg-slate-100 dark:bg-slate-800/70 rounded" />
            <div className="h-4 w-5/6 bg-slate-100 dark:bg-slate-800/70 rounded" />
            <div className="h-4 w-2/3 bg-slate-100 dark:bg-slate-800/70 rounded" />
          </div>
          <div className="flex gap-3 pt-4">
            <div className="h-12 w-32 bg-slate-200 dark:bg-slate-800 rounded-xl" />
            <div className="h-12 flex-1 bg-slate-200 dark:bg-slate-800 rounded-xl" />
          </div>
        </div>
      </div>
    </div>
  )
}
