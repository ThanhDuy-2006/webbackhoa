import { createServerClient } from '@supabase/ssr'
import { NextResponse, type NextRequest } from 'next/server'

const PROTECTED_ROUTES = [
  '/tai-khoan',
  '/tai-khoan/don-hang',
  '/tai-khoan/nap-tien',
  '/thanh-toan',
]

export async function updateSession(request: NextRequest) {
  let supabaseResponse = NextResponse.next({
    request,
  })

  const url = request.nextUrl.clone()
  const pathname = url.pathname
  const isAdminRoute = pathname.startsWith('/admin')
  const isProtectedRoute = PROTECTED_ROUTES.some((route) => pathname.startsWith(route))

  const hasAuthCookie = request.cookies.getAll().some((cookie) => cookie.name.startsWith('sb-'))

  // Fast-path for guests without Supabase auth cookies
  if (!hasAuthCookie) {
    if (isAdminRoute || isProtectedRoute) {
      url.pathname = '/login'
      return NextResponse.redirect(url)
    }
    return supabaseResponse
  }

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll()
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value))
          supabaseResponse = NextResponse.next({
            request,
          })
          cookiesToSet.forEach(({ name, value, options }) =>
            supabaseResponse.cookies.set(name, value, options)
          )
        },
      },
    }
  )

  const { data: claimsData, error: claimsError } = await supabase.auth.getClaims()
  const userId = !claimsError && claimsData?.claims?.sub ? claimsData.claims.sub : null

  // Check roles if user is authenticated and trying to access admin
  if (isAdminRoute) {
    if (!userId) {
      url.pathname = '/login'
      return NextResponse.redirect(url)
    }

    const { data: profile } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', userId)
      .single()

    if (profile?.role !== 'admin') {
      url.pathname = '/'
      return NextResponse.redirect(url)
    }
  }

  if (isProtectedRoute && !userId) {
    url.pathname = '/login'
    return NextResponse.redirect(url)
  }

  // Redirect away from auth pages if logged in
  if ((pathname === '/login' || pathname === '/register') && userId) {
    url.pathname = '/'
    return NextResponse.redirect(url)
  }

  return supabaseResponse
}
