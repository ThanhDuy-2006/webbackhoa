-- Migration: Harden financial RPC authorization, make direct cost split & order refund/cancel atomic,
-- eliminate rounding drift & coupon self-purchase exploit, while preserving negative balance for cost-splitting.

-- 1. Add batch_id to product_revenue_shares so manual cost splits roll back atomically (buyers + sellers)
ALTER TABLE public.product_revenue_shares
  ADD COLUMN IF NOT EXISTS batch_id uuid;

CREATE INDEX IF NOT EXISTS idx_product_revenue_shares_batch_id
  ON public.product_revenue_shares (batch_id)
  WHERE batch_id IS NOT NULL;

-- 2. Harden approve_topup_request (require admin or service_role)
CREATE OR REPLACE FUNCTION public.approve_topup_request(
  p_topup_id uuid,
  p_admin_id uuid,
  p_admin_note text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_caller_id uuid;
  v_caller_role text;
  v_jwt_role text;
  v_effective_admin_id uuid;
  v_topup RECORD;
  v_user RECORD;
  v_new_balance NUMERIC;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'error', 'Chỉ Admin mới có quyền duyệt nạp tiền');
    END IF;
  END IF;

  v_effective_admin_id := COALESCE(v_caller_id, p_admin_id);

  -- 1. Lock the topup request
  SELECT * INTO v_topup
  FROM public.topup_requests
  WHERE id = p_topup_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy yêu cầu nạp tiền');
  END IF;

  IF v_topup.status != 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Yêu cầu này đã được xử lý trước đó');
  END IF;

  -- 2. Lock user profile
  SELECT * INTO v_user
  FROM public.profiles
  WHERE id = v_topup.user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy người dùng');
  END IF;

  v_new_balance := COALESCE(v_user.balance, 0) + v_topup.amount;

  UPDATE public.topup_requests
  SET status = 'approved',
      admin_note = p_admin_note,
      approved_by = v_effective_admin_id,
      approved_at = NOW(),
      updated_at = NOW()
  WHERE id = p_topup_id;

  UPDATE public.profiles
  SET balance = v_new_balance,
      updated_at = NOW()
  WHERE id = v_user.id;

  INSERT INTO public.wallet_transactions (
    user_id,
    type,
    amount,
    balance_before,
    balance_after,
    related_topup_id,
    note
  ) VALUES (
    v_user.id,
    'topup',
    v_topup.amount,
    COALESCE(v_user.balance, 0),
    v_new_balance,
    p_topup_id,
    'Nạp tiền thành công'
  );

  RETURN jsonb_build_object('success', true);
END;
$function$;

-- 3. Harden reject_topup_request (require admin or service_role)
CREATE OR REPLACE FUNCTION public.reject_topup_request(
  p_topup_id uuid,
  p_admin_id uuid,
  p_admin_note text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_caller_id uuid;
  v_caller_role text;
  v_jwt_role text;
  v_effective_admin_id uuid;
  v_topup RECORD;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'error', 'Chỉ Admin mới có quyền từ chối nạp tiền');
    END IF;
  END IF;

  v_effective_admin_id := COALESCE(v_caller_id, p_admin_id);

  SELECT * INTO v_topup
  FROM public.topup_requests
  WHERE id = p_topup_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy yêu cầu nạp tiền');
  END IF;

  IF v_topup.status != 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Yêu cầu này đã được xử lý trước đó');
  END IF;

  UPDATE public.topup_requests
  SET status = 'rejected',
      admin_note = p_admin_note,
      approved_by = v_effective_admin_id,
      approved_at = NOW(),
      updated_at = NOW()
  WHERE id = p_topup_id;

  RETURN jsonb_build_object('success', true);
END;
$function$;

-- 4. Harden approve_withdrawal_request (require admin or service_role)
CREATE OR REPLACE FUNCTION public.approve_withdrawal_request(
  p_withdrawal_id uuid,
  p_admin_id uuid,
  p_admin_note text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_caller_id uuid;
  v_caller_role text;
  v_jwt_role text;
  v_effective_admin_id uuid;
  v_withdrawal RECORD;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'error', 'Chỉ Admin mới có quyền duyệt rút tiền');
    END IF;
  END IF;

  v_effective_admin_id := COALESCE(v_caller_id, p_admin_id);

  SELECT * INTO v_withdrawal
  FROM public.withdrawal_requests
  WHERE id = p_withdrawal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy yêu cầu rút tiền');
  END IF;

  IF v_withdrawal.status != 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Yêu cầu này đã được xử lý trước đó (' || v_withdrawal.status || ')');
  END IF;

  UPDATE public.withdrawal_requests
  SET status = 'approved',
      admin_note = p_admin_note,
      processed_by = v_effective_admin_id,
      processed_at = NOW(),
      updated_at = NOW()
  WHERE id = p_withdrawal_id;

  INSERT INTO public.notifications (
    user_id,
    title,
    message,
    type,
    is_read,
    link
  ) VALUES (
    v_withdrawal.user_id,
    'Rút tiền thành công',
    'Yêu cầu rút ' || to_char(v_withdrawal.amount, 'FM999,999,999') || 'đ về ngân hàng ' || v_withdrawal.bank_name || ' đã được Admin phê duyệt và chuyển khoản thành công.',
    'withdrawal',
    false,
    '/tai-khoan/rut-tien'
  );

  INSERT INTO public.admin_logs (
    admin_id,
    action,
    target_table,
    target_id,
    metadata
  ) VALUES (
    v_effective_admin_id,
    'APPROVE_WITHDRAWAL',
    'withdrawal_requests',
    p_withdrawal_id,
    jsonb_build_object(
      'amount', v_withdrawal.amount,
      'user_id', v_withdrawal.user_id,
      'bank_name', v_withdrawal.bank_name,
      'account_number', v_withdrawal.account_number,
      'admin_note', p_admin_note
    )
  );

  RETURN jsonb_build_object('success', true);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 5. Harden reject_withdrawal_request (require admin or service_role)
CREATE OR REPLACE FUNCTION public.reject_withdrawal_request(
  p_withdrawal_id uuid,
  p_admin_id uuid,
  p_admin_note text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_caller_id uuid;
  v_caller_role text;
  v_jwt_role text;
  v_effective_admin_id uuid;
  v_withdrawal RECORD;
  v_user RECORD;
  v_new_balance NUMERIC;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'error', 'Chỉ Admin mới có quyền từ chối rút tiền');
    END IF;
  END IF;

  v_effective_admin_id := COALESCE(v_caller_id, p_admin_id);

  IF p_admin_note IS NULL OR length(trim(p_admin_note)) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Vui lòng nhập lý do từ chối yêu cầu rút tiền');
  END IF;

  SELECT * INTO v_withdrawal
  FROM public.withdrawal_requests
  WHERE id = p_withdrawal_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy yêu cầu rút tiền');
  END IF;

  IF v_withdrawal.status != 'pending' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Yêu cầu này đã được xử lý trước đó (' || v_withdrawal.status || ')');
  END IF;

  SELECT * INTO v_user
  FROM public.profiles
  WHERE id = v_withdrawal.user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy người dùng');
  END IF;

  v_new_balance := COALESCE(v_user.balance, 0) + v_withdrawal.amount;

  UPDATE public.profiles
  SET balance = v_new_balance,
      updated_at = NOW()
  WHERE id = v_user.id;

  UPDATE public.withdrawal_requests
  SET status = 'rejected',
      admin_note = trim(p_admin_note),
      processed_by = v_effective_admin_id,
      processed_at = NOW(),
      updated_at = NOW()
  WHERE id = p_withdrawal_id;

  INSERT INTO public.wallet_transactions (
    user_id,
    type,
    amount,
    balance_before,
    balance_after,
    related_withdrawal_id,
    note
  ) VALUES (
    v_user.id,
    'withdrawal_refund',
    v_withdrawal.amount,
    COALESCE(v_user.balance, 0),
    v_new_balance,
    p_withdrawal_id,
    'Hoàn tiền yêu cầu rút: ' || trim(p_admin_note)
  );

  INSERT INTO public.notifications (
    user_id,
    title,
    message,
    type,
    is_read,
    link
  ) VALUES (
    v_user.id,
    'Yêu cầu rút tiền bị từ chối',
    'Yêu cầu rút ' || to_char(v_withdrawal.amount, 'FM999,999,999') || 'đ đã bị từ chối. Lý do: ' || trim(p_admin_note) || '. Số tiền đã được hoàn trả lại vào ví của bạn.',
    'withdrawal',
    false,
    '/tai-khoan/rut-tien'
  );

  INSERT INTO public.admin_logs (
    admin_id,
    action,
    target_table,
    target_id,
    metadata
  ) VALUES (
    v_effective_admin_id,
    'REJECT_WITHDRAWAL',
    'withdrawal_requests',
    p_withdrawal_id,
    jsonb_build_object(
      'amount', v_withdrawal.amount,
      'user_id', v_withdrawal.user_id,
      'bank_name', v_withdrawal.bank_name,
      'account_number', v_withdrawal.account_number,
      'admin_note', trim(p_admin_note)
    )
  );

  RETURN jsonb_build_object('success', true);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 6. Harden request_wallet_withdrawal (block is_blocked & deleted accounts)
CREATE OR REPLACE FUNCTION public.request_wallet_withdrawal(
  p_amount numeric,
  p_bank_name text DEFAULT NULL::text,
  p_account_number text DEFAULT NULL::text,
  p_account_name text DEFAULT NULL::text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_user_id UUID;
  v_user RECORD;
  v_new_balance NUMERIC;
  v_withdrawal_id UUID;
  v_effective_bank TEXT;
  v_effective_acc_num TEXT;
  v_effective_acc_name TEXT;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
  END IF;

  IF p_amount IS NULL OR p_amount <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Số tiền rút phải lớn hơn 0');
  END IF;

  v_effective_bank := COALESCE(NULLIF(trim(p_bank_name), ''), 'Chưa cung cấp');
  v_effective_acc_num := COALESCE(NULLIF(trim(p_account_number), ''), 'Chưa cung cấp');
  v_effective_acc_name := upper(COALESCE(NULLIF(trim(p_account_name), ''), 'Chưa cung cấp'));

  SELECT * INTO v_user
  FROM public.profiles
  WHERE id = v_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy thông tin tài khoản');
  END IF;

  IF COALESCE(v_user.is_blocked, false) OR COALESCE(v_user.email, '') ILIKE '%@deleted.local' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Tài khoản đang bị khóa hoặc đã vô hiệu hóa');
  END IF;

  IF COALESCE(v_user.balance, 0) < p_amount THEN
    RETURN jsonb_build_object('success', false, 'error', 'Số dư ví khả dụng không đủ để rút số tiền này');
  END IF;

  v_new_balance := v_user.balance - p_amount;

  UPDATE public.profiles
  SET balance = v_new_balance,
      updated_at = NOW()
  WHERE id = v_user_id;

  INSERT INTO public.withdrawal_requests (
    user_id,
    amount,
    bank_name,
    account_number,
    account_name,
    status
  ) VALUES (
    v_user_id,
    p_amount,
    v_effective_bank,
    v_effective_acc_num,
    v_effective_acc_name,
    'pending'
  ) RETURNING id INTO v_withdrawal_id;

  INSERT INTO public.wallet_transactions (
    user_id,
    type,
    amount,
    balance_before,
    balance_after,
    related_withdrawal_id,
    note
  ) VALUES (
    v_user_id,
    'withdrawal',
    -p_amount,
    v_user.balance,
    v_new_balance,
    v_withdrawal_id,
    'Yêu cầu rút tiền về ' || v_effective_bank || ' (' || v_effective_acc_num || ')'
  );

  RETURN jsonb_build_object(
    'success', true,
    'withdrawal_id', v_withdrawal_id,
    'new_balance', v_new_balance
  );
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 7. Fix atomic_c2c_checkout (allocate coupon discount proportionally so seller payouts never exceed buyer payment)
CREATE OR REPLACE FUNCTION public.atomic_c2c_checkout(
  p_idempotency_key uuid,
  p_request_hash text,
  p_items jsonb,
  p_receiver_name text,
  p_receiver_phone text,
  p_receiver_address text,
  p_note text DEFAULT ''::text,
  p_coupon_code text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_buyer_id UUID;
  v_existing_order_id UUID;
  v_existing_hash TEXT;
  v_fee_bps INTEGER;
  v_buyer_balance NUMERIC;
  v_buyer_blocked BOOLEAN;
  v_total_amount NUMERIC := 0;
  v_discount_amount NUMERIC := 0;
  v_final_amount NUMERIC := 0;
  v_order_code TEXT;
  v_parent_order_id UUID;
  v_product_price NUMERIC;
  v_product_sale_price NUMERIC;
  v_product_name TEXT;
  v_seller_id UUID;
  v_product_source TEXT;
  v_product_stock INTEGER;
  v_listing_status TEXT;
  v_is_active BOOLEAN;
  v_deleted_at TIMESTAMPTZ;
  v_variant_price NUMERIC;
  v_variant_stock INTEGER;
  v_authoritative_price NUMERIC;
  v_current_stock INTEGER;
  v_item_subtotal NUMERIC;
  v_item_fee NUMERIC;
  v_item_seller_amount NUMERIC;
  v_seller_record RECORD;
  v_seller_order_id UUID;
  v_prev_pending NUMERIC;
  v_item_record RECORD;
  v_coupon_record RECORD;
  v_remaining_discount NUMERIC := 0;
  v_seller_discount NUMERIC := 0;
  v_seller_net_earnings NUMERIC := 0;
  v_seller_count INTEGER := 0;
  v_seller_idx INTEGER := 0;
BEGIN
  v_buyer_id := auth.uid();
  IF v_buyer_id IS NULL THEN
    RAISE EXCEPTION 'Vui lòng đăng nhập để thanh toán';
  END IF;

  IF p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'Mã chống trùng lặp (idempotency_key) là bắt buộc';
  END IF;

  SELECT id, request_hash INTO v_existing_order_id, v_existing_hash
  FROM public.orders
  WHERE user_id = v_buyer_id AND idempotency_key = p_idempotency_key;

  IF v_existing_order_id IS NOT NULL THEN
    IF v_existing_hash <> p_request_hash THEN
      RAISE EXCEPTION 'Idempotency key đã được sử dụng với payload khác';
    END IF;
    RETURN v_existing_order_id;
  END IF;

  SELECT balance, is_blocked INTO v_buyer_balance, v_buyer_blocked
  FROM public.profiles
  WHERE id = v_buyer_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Tài khoản người mua không tồn tại';
  END IF;

  IF v_buyer_blocked THEN
    RAISE EXCEPTION 'Tài khoản người mua đang bị khóa';
  END IF;

  v_fee_bps := 0;

  CREATE TEMP TABLE tmp_cart_items ON COMMIT DROP AS
  SELECT
    (elem->>'product_id')::UUID as product_id,
    CASE WHEN (elem->>'variant_id') IS NOT NULL AND (elem->>'variant_id') <> '' THEN (elem->>'variant_id')::UUID ELSE NULL END as variant_id,
    SUM((elem->>'quantity')::INTEGER)::INTEGER as quantity
  FROM jsonb_array_elements(p_items) elem
  GROUP BY 1, 2;

  FOR v_item_record IN SELECT * FROM tmp_cart_items ORDER BY product_id, variant_id
  LOOP
    IF v_item_record.quantity <= 0 THEN
      RAISE EXCEPTION 'Số lượng sản phẩm không hợp lệ';
    END IF;

    SELECT name, price, sale_price, stock, seller_id, product_source, listing_status, is_active, deleted_at
    INTO v_product_name, v_product_price, v_product_sale_price, v_product_stock, v_seller_id, v_product_source, v_listing_status, v_is_active, v_deleted_at
    FROM public.products
    WHERE id = v_item_record.product_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Sản phẩm % không tồn tại', v_item_record.product_id;
    END IF;

    IF v_listing_status <> 'active' OR NOT v_is_active OR v_deleted_at IS NOT NULL THEN
      RAISE EXCEPTION 'Sản phẩm "%" hiện không còn mở bán', v_product_name;
    END IF;

    IF v_item_record.variant_id IS NOT NULL THEN
      SELECT price, stock INTO v_variant_price, v_variant_stock
      FROM public.product_variants
      WHERE id = v_item_record.variant_id AND product_id = v_item_record.product_id AND is_active = true
      FOR UPDATE;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Biến thể sản phẩm không tồn tại hoặc đã ngừng bán';
      END IF;

      v_authoritative_price := COALESCE(v_variant_price, v_product_sale_price, v_product_price);
      v_current_stock := v_variant_stock;
    ELSE
      v_authoritative_price := COALESCE(v_product_sale_price, v_product_price);
      v_current_stock := v_product_stock;
    END IF;

    IF v_authoritative_price IS NULL THEN
      RAISE EXCEPTION 'Không thể xác định giá sản phẩm "%"', v_product_name;
    END IF;

    IF v_current_stock < v_item_record.quantity THEN
      RAISE EXCEPTION 'Sản phẩm "%" chỉ còn % sản phẩm trong kho', v_product_name, v_current_stock;
    END IF;

    v_item_subtotal := v_authoritative_price * v_item_record.quantity;
    v_total_amount := v_total_amount + v_item_subtotal;
  END LOOP;

  IF p_coupon_code IS NOT NULL AND p_coupon_code <> '' THEN
    SELECT * INTO v_coupon_record
    FROM public.coupons
    WHERE code = upper(p_coupon_code) AND is_active = true AND is_deleted = false
      AND end_date >= now() AND start_date <= now()
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Mã giảm giá không hợp lệ hoặc đã hết hạn';
    END IF;

    IF v_coupon_record.usage_limit IS NOT NULL AND v_coupon_record.used_count >= v_coupon_record.usage_limit THEN
      RAISE EXCEPTION 'Mã giảm giá đã hết lượt sử dụng';
    END IF;

    IF v_total_amount < v_coupon_record.min_order_amount THEN
      RAISE EXCEPTION 'Đơn hàng chưa đạt giá trị tối thiểu để dùng mã này';
    END IF;

    IF v_coupon_record.discount_type = 'percent' THEN
      v_discount_amount := (v_total_amount * v_coupon_record.discount_value) / 100.0;
      IF v_coupon_record.max_discount_amount IS NOT NULL AND v_discount_amount > v_coupon_record.max_discount_amount THEN
        v_discount_amount := v_coupon_record.max_discount_amount;
      END IF;
    ELSE
      v_discount_amount := v_coupon_record.discount_value;
    END IF;

    v_discount_amount := LEAST(v_total_amount, FLOOR(v_discount_amount));
    UPDATE public.coupons SET used_count = used_count + 1 WHERE id = v_coupon_record.id;
  END IF;

  v_final_amount := GREATEST(0, v_total_amount - v_discount_amount);

  IF v_buyer_balance < v_final_amount THEN
    RAISE EXCEPTION 'Số dư ví không đủ. Cần %đ nhưng số dư hiện tại là %đ', v_final_amount, v_buyer_balance;
  END IF;

  v_order_code := 'ORD-' || FLOOR(EXTRACT(EPOCH FROM now()))::TEXT || '-' || FLOOR(RANDOM() * 8999 + 1000)::TEXT;

  BEGIN
    INSERT INTO public.orders (
      user_id, order_code, total_amount, discount_amount, final_amount,
      status, payment_status, payment_method, receiver_name, receiver_phone, receiver_address, note,
      idempotency_key, request_hash
    )
    VALUES (
      v_buyer_id, v_order_code, v_total_amount, v_discount_amount, v_final_amount,
      'completed', 'paid', 'wallet', p_receiver_name, p_receiver_phone, p_receiver_address, p_note,
      p_idempotency_key, p_request_hash
    )
    RETURNING id INTO v_parent_order_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT id INTO v_parent_order_id FROM public.orders WHERE user_id = v_buyer_id AND idempotency_key = p_idempotency_key;
    IF v_parent_order_id IS NOT NULL THEN
      RETURN v_parent_order_id;
    END IF;
    RAISE EXCEPTION 'Lỗi hệ thống khi tạo đơn hàng, vui lòng thử lại';
  END;

  UPDATE public.profiles
  SET balance = balance - v_final_amount
  WHERE id = v_buyer_id;

  INSERT INTO public.wallet_transactions (
    user_id, amount, type, note, balance_before, balance_after, related_order_id
  )
  VALUES (
    v_buyer_id, -v_final_amount, 'payment', 'Thanh toán đơn hàng #' || v_order_code, v_buyer_balance, v_buyer_balance - v_final_amount, v_parent_order_id
  );

  FOR v_item_record IN SELECT * FROM tmp_cart_items ORDER BY product_id, variant_id
  LOOP
    SELECT name, price, sale_price, seller_id
    INTO v_product_name, v_product_price, v_product_sale_price, v_seller_id
    FROM public.products WHERE id = v_item_record.product_id;

    IF v_item_record.variant_id IS NOT NULL THEN
      SELECT price INTO v_variant_price
      FROM public.product_variants WHERE id = v_item_record.variant_id;
      v_authoritative_price := COALESCE(v_variant_price, v_product_sale_price, v_product_price);
    ELSE
      v_authoritative_price := COALESCE(v_product_sale_price, v_product_price);
    END IF;

    v_item_subtotal := v_authoritative_price * v_item_record.quantity;
    v_item_fee := FLOOR(v_item_subtotal * v_fee_bps / 10000.0);
    v_item_seller_amount := v_item_subtotal - v_item_fee;

    IF v_item_record.variant_id IS NOT NULL THEN
      UPDATE public.product_variants SET stock = stock - v_item_record.quantity WHERE id = v_item_record.variant_id;
    ELSE
      UPDATE public.products SET stock = stock - v_item_record.quantity WHERE id = v_item_record.product_id;
    END IF;

    INSERT INTO public.order_items (
      order_id, product_id, product_name, product_price, quantity, subtotal,
      seller_id, unit_price, platform_fee_bps, platform_fee, seller_amount, seller_payment_status
    )
    VALUES (
      v_parent_order_id, v_item_record.product_id, v_product_name, v_product_price, v_item_record.quantity, v_item_subtotal,
      v_seller_id, v_authoritative_price, v_fee_bps, v_item_fee, v_item_seller_amount, 'completed'
    );
  END LOOP;

  SELECT COUNT(DISTINCT seller_id) INTO v_seller_count
  FROM public.order_items
  WHERE order_id = v_parent_order_id AND seller_id IS NOT NULL;

  v_remaining_discount := v_discount_amount;

  FOR v_seller_record IN
    SELECT seller_id, SUM(subtotal) as seller_subtotal, SUM(platform_fee) as seller_fee, SUM(seller_amount) as seller_earnings
    FROM public.order_items
    WHERE order_id = v_parent_order_id AND seller_id IS NOT NULL
    GROUP BY seller_id
    ORDER BY seller_id
  LOOP
    v_seller_idx := v_seller_idx + 1;

    -- Allocate coupon discount proportionally across sellers so total seller earnings <= v_final_amount
    IF v_discount_amount > 0 AND v_total_amount > 0 THEN
      IF v_seller_idx = v_seller_count THEN
        v_seller_discount := LEAST(v_seller_record.seller_earnings, v_remaining_discount);
      ELSE
        v_seller_discount := LEAST(
          v_seller_record.seller_earnings,
          FLOOR(v_discount_amount * (v_seller_record.seller_subtotal / v_total_amount))
        );
      END IF;
      v_remaining_discount := GREATEST(0, v_remaining_discount - v_seller_discount);
    ELSE
      v_seller_discount := 0;
    END IF;

    v_seller_net_earnings := GREATEST(0, v_seller_record.seller_earnings - v_seller_discount);

    INSERT INTO public.seller_orders (
      parent_order_id, seller_id, buyer_id, subtotal, platform_fee_bps, platform_fee, seller_earnings, status, payment_status
    )
    VALUES (
      v_parent_order_id, v_seller_record.seller_id, v_buyer_id,
      v_seller_record.seller_subtotal, v_fee_bps, v_seller_record.seller_fee, v_seller_net_earnings,
      'completed', 'paid'
    )
    RETURNING id INTO v_seller_order_id;

    UPDATE public.order_items
    SET seller_order_id = v_seller_order_id
    WHERE order_id = v_parent_order_id AND seller_id = v_seller_record.seller_id;

    IF v_seller_net_earnings > 0 THEN
      SELECT balance INTO v_prev_pending
      FROM public.profiles
      WHERE id = v_seller_record.seller_id
      FOR UPDATE;

      UPDATE public.profiles
      SET balance = COALESCE(balance, 0) + v_seller_net_earnings
      WHERE id = v_seller_record.seller_id;

      INSERT INTO public.wallet_transactions (
        user_id, amount, type, note, balance_before, balance_after, related_order_id
      )
      VALUES (
        v_seller_record.seller_id, v_seller_net_earnings, 'revenue_share',
        'Thu nhập từ đơn hàng #' || v_order_code, COALESCE(v_prev_pending, 0), COALESCE(v_prev_pending, 0) + v_seller_net_earnings, v_parent_order_id
      );
    END IF;
  END LOOP;

  RETURN v_parent_order_id;
END;
$function$;

-- 8. New atomic RPC: execute_direct_cost_split (single Postgres transaction, exact integer allocation, allows negative balance)
CREATE OR REPLACE FUNCTION public.execute_direct_cost_split(
  p_products jsonb,
  p_sharing_method text,
  p_recipients jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_admin_id uuid;
  v_admin_profile RECORD;
  v_admin_name text;
  v_batch_id uuid := gen_random_uuid();
  v_total_net_amount numeric := 0;
  v_recipient_count integer := 0;
  v_total_pct numeric := 0;
  v_total_fixed numeric := 0;
  v_total_deducted numeric := 0;
  v_combined_product_names text := '';
  v_prod_elem jsonb;
  v_product_id uuid;
  v_variant_id uuid;
  v_qty integer;
  v_amount numeric;
  v_discount numeric;
  v_net numeric;
  v_prod_row RECORD;
  v_var_row RECORD;
  v_prod_name text;
  v_seller_id uuid;
  v_item_desc text;
  v_stock_before integer;
  v_stock_after integer;
  v_rec RECORD;
  v_base_total numeric := 0;
  v_remainder integer := 0;
  v_idx integer := 0;
  v_share_amount numeric;
  v_prof_balance numeric;
  v_prof_name text;
  v_new_balance numeric;
  v_tx_id uuid;
  v_seller RECORD;
  v_seller_count integer := 0;
  v_seller_idx integer := 0;
  v_seller_allocated numeric := 0;
  v_seller_share numeric;
  v_seller_products text;
  v_method_desc text;
BEGIN
  v_admin_id := auth.uid();
  IF v_admin_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
  END IF;

  SELECT id, full_name, email, role, revenue_role INTO v_admin_profile
  FROM public.profiles
  WHERE id = v_admin_id;

  IF NOT FOUND OR (
    COALESCE(v_admin_profile.role, '') <> 'admin'
    AND COALESCE(v_admin_profile.revenue_role, '') NOT IN ('super_admin', 'revenue_manager')
  ) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Bạn không có quyền thực hiện chia tiền');
  END IF;

  v_admin_name := COALESCE(NULLIF(trim(v_admin_profile.full_name), ''), v_admin_profile.email, 'Admin');

  IF p_products IS NULL OR jsonb_typeof(p_products) <> 'array' OR jsonb_array_length(p_products) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Vui lòng chọn ít nhất một sản phẩm');
  END IF;

  IF p_sharing_method NOT IN ('equal', 'percentage', 'fixed') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Phương thức chia tiền không hợp lệ');
  END IF;

  IF p_recipients IS NULL OR jsonb_typeof(p_recipients) <> 'array' OR jsonb_array_length(p_recipients) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Vui lòng chọn ít nhất một người nhận');
  END IF;

  CREATE TEMP TABLE tmp_split_recipients (
    seq integer,
    user_id uuid,
    percentage numeric,
    fixed_amount numeric,
    share_amount numeric DEFAULT 0
  ) ON COMMIT DROP;

  INSERT INTO tmp_split_recipients (seq, user_id, percentage, fixed_amount)
  SELECT
    ordinality::integer,
    (elem->>'user_id')::uuid,
    COALESCE((elem->>'percentage')::numeric, 0),
    COALESCE((elem->>'fixed_amount')::numeric, 0)
  FROM jsonb_array_elements(p_recipients) WITH ORDINALITY AS t(elem, ordinality);

  SELECT COUNT(*) INTO v_recipient_count FROM tmp_split_recipients;

  IF v_recipient_count <> (SELECT COUNT(DISTINCT user_id) FROM tmp_split_recipients) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Một người nhận không thể xuất hiện nhiều lần');
  END IF;

  IF EXISTS (
    SELECT 1 FROM tmp_split_recipients r
    LEFT JOIN public.profiles p ON p.id = r.user_id
    WHERE p.id IS NULL OR COALESCE(p.email, '') ILIKE '%@deleted.local'
  ) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không thể khấu trừ hoặc chia tiền cho tài khoản đã xóa');
  END IF;

  CREATE TEMP TABLE tmp_split_sellers (
    seller_id uuid PRIMARY KEY,
    net_amount numeric DEFAULT 0,
    product_names text DEFAULT ''
  ) ON COMMIT DROP;

  -- Lock products/variants, verify & decrement stock, log inventory, accumulate net per seller
  FOR v_prod_elem IN SELECT * FROM jsonb_array_elements(p_products)
  LOOP
    v_product_id := NULLIF(v_prod_elem->>'product_id', '')::uuid;
    v_variant_id := NULLIF(v_prod_elem->>'variant_id', '')::uuid;
    v_qty := COALESCE((v_prod_elem->>'quantity')::integer, 0);
    v_amount := COALESCE((v_prod_elem->>'amount')::numeric, 0);
    v_discount := COALESCE((v_prod_elem->>'discount')::numeric, 0);

    IF v_qty <= 0 THEN
      RETURN jsonb_build_object('success', false, 'error', 'Số lượng sản phẩm chia tiền phải lớn hơn 0');
    END IF;
    IF v_amount < 0 OR v_discount < 0 THEN
      RETURN jsonb_build_object('success', false, 'error', 'Giá hoặc giảm giá không hợp lệ');
    END IF;

    v_net := GREATEST(0, ROUND((v_amount * v_qty) - v_discount, 0));
    v_total_net_amount := v_total_net_amount + v_net;

    v_prod_name := 'Sản phẩm trực tiếp';
    v_seller_id := NULL;

    IF v_variant_id IS NOT NULL THEN
      SELECT id, name, product_id, stock INTO v_var_row
      FROM public.product_variants
      WHERE id = v_variant_id
      FOR UPDATE;

      IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy biến thể sản phẩm');
      END IF;

      SELECT id, name, seller_id INTO v_prod_row
      FROM public.products
      WHERE id = v_var_row.product_id
      FOR UPDATE;

      v_stock_before := COALESCE(v_var_row.stock, 0);
      IF v_stock_before < v_qty THEN
        RETURN jsonb_build_object('success', false, 'error', 'Tồn kho không đủ cho biến thể "' || COALESCE(v_var_row.name, '') || '" (còn ' || v_stock_before || ')');
      END IF;

      v_stock_after := v_stock_before - v_qty;
      UPDATE public.product_variants SET stock = v_stock_after WHERE id = v_variant_id;

      INSERT INTO public.inventory_logs (product_id, variant_id, type, qty_before, qty_after, reason, created_by)
      VALUES (v_var_row.product_id, v_variant_id, 'EXPORT', v_stock_before, v_stock_after, 'Xuất kho khi chia tiền trực tiếp', v_admin_id);

      v_prod_name := CASE WHEN v_prod_row.name IS NOT NULL THEN v_prod_row.name || ' (' || v_var_row.name || ')' ELSE v_var_row.name END;
      v_seller_id := v_prod_row.seller_id;
    ELSIF v_product_id IS NOT NULL THEN
      SELECT id, name, seller_id, stock INTO v_prod_row
      FROM public.products
      WHERE id = v_product_id AND deleted_at IS NULL
      FOR UPDATE;

      IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy sản phẩm');
      END IF;

      v_stock_before := COALESCE(v_prod_row.stock, 0);
      IF v_stock_before < v_qty THEN
        RETURN jsonb_build_object('success', false, 'error', 'Sản phẩm "' || v_prod_row.name || '" chỉ còn ' || v_stock_before || ' trong kho');
      END IF;

      v_stock_after := v_stock_before - v_qty;
      UPDATE public.products SET stock = v_stock_after WHERE id = v_product_id;

      INSERT INTO public.inventory_logs (product_id, variant_id, type, qty_before, qty_after, reason, created_by)
      VALUES (v_product_id, NULL, 'EXPORT', v_stock_before, v_stock_after, 'Xuất kho khi chia tiền trực tiếp', v_admin_id);

      v_prod_name := v_prod_row.name;
      v_seller_id := v_prod_row.seller_id;
    END IF;

    v_item_desc := v_prod_name || ' (SL: ' || v_qty || ')';
    v_combined_product_names := CASE WHEN v_combined_product_names = '' THEN v_item_desc ELSE v_combined_product_names || ', ' || v_item_desc END;

    IF v_seller_id IS NOT NULL AND v_net > 0 THEN
      INSERT INTO tmp_split_sellers (seller_id, net_amount, product_names)
      VALUES (v_seller_id, v_net, v_item_desc)
      ON CONFLICT (seller_id) DO UPDATE
      SET net_amount = tmp_split_sellers.net_amount + EXCLUDED.net_amount,
          product_names = tmp_split_sellers.product_names || ', ' || EXCLUDED.product_names;
    END IF;
  END LOOP;

  v_total_net_amount := ROUND(v_total_net_amount, 0);

  IF v_total_net_amount <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Tổng số tiền cần chia phải lớn hơn 0');
  END IF;

  -- Validate & allocate exact integer deductions (zero rounding drift)
  IF p_sharing_method = 'percentage' THEN
    SELECT COALESCE(SUM(percentage), 0) INTO v_total_pct FROM tmp_split_recipients;
    IF ABS(v_total_pct - 100) > 0.01 THEN
      RETURN jsonb_build_object('success', false, 'error', 'Tổng tỷ lệ phần trăm phải bằng đúng 100%');
    END IF;
    IF EXISTS (SELECT 1 FROM tmp_split_recipients WHERE percentage <= 0) THEN
      RETURN jsonb_build_object('success', false, 'error', 'Tỷ lệ phần trăm của mỗi người phải lớn hơn 0');
    END IF;

    UPDATE tmp_split_recipients
    SET share_amount = FLOOR((v_total_net_amount * percentage) / 100.0);

    SELECT COALESCE(SUM(share_amount), 0) INTO v_base_total FROM tmp_split_recipients;
    v_remainder := (v_total_net_amount - v_base_total)::integer;

    IF v_remainder > 0 THEN
      UPDATE tmp_split_recipients
      SET share_amount = share_amount + 1
      WHERE seq <= v_remainder;
    END IF;
  ELSIF p_sharing_method = 'fixed' THEN
    IF EXISTS (SELECT 1 FROM tmp_split_recipients WHERE fixed_amount <= 0) THEN
      RETURN jsonb_build_object('success', false, 'error', 'Số tiền cố định của mỗi người phải lớn hơn 0');
    END IF;
    SELECT COALESCE(SUM(ROUND(fixed_amount, 0)), 0) INTO v_total_fixed FROM tmp_split_recipients;
    IF v_total_fixed > v_total_net_amount THEN
      RETURN jsonb_build_object('success', false, 'error', 'Tổng số tiền cố định (' || v_total_fixed || 'đ) vượt quá tổng tiền sản phẩm (' || v_total_net_amount || 'đ)');
    END IF;
    UPDATE tmp_split_recipients SET share_amount = ROUND(fixed_amount, 0);
  ELSE
    -- equal
    UPDATE tmp_split_recipients SET share_amount = FLOOR(v_total_net_amount / v_recipient_count);
    SELECT COALESCE(SUM(share_amount), 0) INTO v_base_total FROM tmp_split_recipients;
    v_remainder := (v_total_net_amount - v_base_total)::integer;
    IF v_remainder > 0 THEN
      UPDATE tmp_split_recipients
      SET share_amount = share_amount + 1
      WHERE seq <= v_remainder;
    END IF;
  END IF;

  -- Deduct from each recipient (preserving negative balance allowance)
  FOR v_rec IN SELECT * FROM tmp_split_recipients ORDER BY user_id
  LOOP
    v_share_amount := ROUND(v_rec.share_amount, 0);
    IF v_share_amount <= 0 THEN
      CONTINUE;
    END IF;

    v_total_deducted := v_total_deducted + v_share_amount;

    SELECT COALESCE(balance, 0), COALESCE(NULLIF(trim(full_name), ''), email, 'Thành viên')
    INTO v_prof_balance, v_prof_name
    FROM public.profiles
    WHERE id = v_rec.user_id
    FOR UPDATE;

    v_new_balance := v_prof_balance - v_share_amount;

    UPDATE public.profiles
    SET balance = v_new_balance
    WHERE id = v_rec.user_id;

    INSERT INTO public.wallet_transactions (
      user_id, type, amount, balance_before, balance_after, note
    ) VALUES (
      v_rec.user_id,
      'revenue_share',
      -v_share_amount,
      v_prof_balance,
      v_new_balance,
      'Trừ tiền chia sẻ chi phí: ' || v_combined_product_names || ' (Tổng trừ: -' || to_char(v_share_amount, 'FM999,999,999') || 'đ)'
    ) RETURNING id INTO v_tx_id;

    INSERT INTO public.product_revenue_shares (
      recipient_id, amount, percentage, status, wallet_transaction_id,
      order_code_snapshot, product_name_snapshot, admin_name_snapshot, recipient_name_snapshot, batch_id
    ) VALUES (
      v_rec.user_id,
      -v_share_amount,
      CASE
        WHEN p_sharing_method = 'percentage' THEN v_rec.percentage
        WHEN p_sharing_method = 'equal' THEN ROUND(100.0 / v_recipient_count, 2)
        ELSE NULL
      END,
      'completed',
      v_tx_id,
      'MANUAL',
      v_combined_product_names,
      v_admin_name,
      v_prof_name,
      v_batch_id
    );

    INSERT INTO public.notifications (
      user_id, title, message, type, is_read, link
    ) VALUES (
      v_rec.user_id,
      'Chia sẻ chi phí sản phẩm',
      'Tài khoản bị khấu trừ chi phí ' || v_combined_product_names || ': -' || to_char(v_share_amount, 'FM999,999,999') || 'đ',
      'revenue_share',
      false,
      '/tai-khoan/chia-tien'
    );
  END LOOP;

  -- Credit sellers proportionally (exact integer allocation summing to total_deducted)
  SELECT COUNT(*) INTO v_seller_count FROM tmp_split_sellers WHERE net_amount > 0;

  IF v_total_deducted > 0 AND v_total_net_amount > 0 AND v_seller_count > 0 THEN
    FOR v_seller IN SELECT * FROM tmp_split_sellers WHERE net_amount > 0 ORDER BY seller_id
    LOOP
      v_seller_idx := v_seller_idx + 1;
      IF v_seller_idx = v_seller_count THEN
        v_seller_share := GREATEST(0, v_total_deducted - v_seller_allocated);
      ELSE
        v_seller_share := FLOOR(v_total_deducted * (v_seller.net_amount / v_total_net_amount));
      END IF;
      v_seller_allocated := v_seller_allocated + v_seller_share;

      IF v_seller_share <= 0 THEN
        CONTINUE;
      END IF;

      SELECT COALESCE(balance, 0), COALESCE(NULLIF(trim(full_name), ''), email, 'Người bán')
      INTO v_prof_balance, v_prof_name
      FROM public.profiles
      WHERE id = v_seller.seller_id
      FOR UPDATE;

      IF NOT FOUND THEN
        CONTINUE;
      END IF;

      v_new_balance := v_prof_balance + v_seller_share;
      v_seller_products := COALESCE(NULLIF(v_seller.product_names, ''), v_combined_product_names);

      UPDATE public.profiles
      SET balance = v_new_balance
      WHERE id = v_seller.seller_id;

      INSERT INTO public.wallet_transactions (
        user_id, type, amount, balance_before, balance_after, note
      ) VALUES (
        v_seller.seller_id,
        'revenue_share',
        v_seller_share,
        v_prof_balance,
        v_new_balance,
        'Nhận tiền bán/chia sẻ sản phẩm: ' || v_seller_products || ' (+' || to_char(v_seller_share, 'FM999,999,999') || 'đ)'
      ) RETURNING id INTO v_tx_id;

      INSERT INTO public.product_revenue_shares (
        recipient_id, amount, percentage, status, wallet_transaction_id,
        order_code_snapshot, product_name_snapshot, admin_name_snapshot, recipient_name_snapshot, batch_id
      ) VALUES (
        v_seller.seller_id,
        v_seller_share,
        NULL,
        'completed',
        v_tx_id,
        'MANUAL',
        '[Doanh thu người bán] ' || v_seller_products,
        v_admin_name,
        v_prof_name || ' (Người bán)',
        v_batch_id
      );

      INSERT INTO public.notifications (
        user_id, title, message, type, is_read, link
      ) VALUES (
        v_seller.seller_id,
        'Nhận tiền bán sản phẩm',
        'Bạn được cộng +' || to_char(v_seller_share, 'FM999,999,999') || 'đ từ việc chia tiền sản phẩm: ' || v_seller_products,
        'revenue_share',
        false,
        '/tai-khoan/lich-su-giao-dich'
      );
    END LOOP;
  END IF;

  v_method_desc := CASE p_sharing_method
    WHEN 'equal' THEN 'chia đều'
    WHEN 'percentage' THEN 'chia theo %'
    ELSE 'chia tiền cố định'
  END;

  INSERT INTO public.revenue_share_activities (
    admin_name, product_name, recipients_count, total_amount, description
  ) VALUES (
    v_admin_name,
    v_combined_product_names,
    v_recipient_count,
    v_total_deducted,
    'Admin ' || v_admin_name || ' đã chia chi phí trực tiếp: ' || v_combined_product_names || ' cho ' || v_recipient_count || ' người (' || v_method_desc || '). Tổng trừ: -' || to_char(v_total_deducted, 'FM999,999,999') || 'đ.'
  );

  INSERT INTO public.admin_logs (
    admin_id, action, target_table, metadata
  ) VALUES (
    v_admin_id,
    'direct_cost_split',
    'product_revenue_shares',
    jsonb_build_object(
      'batch_id', v_batch_id,
      'products_desc', v_combined_product_names,
      'total_net_amount', v_total_net_amount,
      'total_deducted', v_total_deducted,
      'method', p_sharing_method,
      'recipients_count', v_recipient_count
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'batch_id', v_batch_id,
    'totalDeducted', v_total_deducted,
    'recipientCount', v_recipient_count
  );
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 9. Upgrade manual_rollback_revenue_share (atomic batch reversal when batch_id is set + fresh FOR UPDATE balance lock)
CREATE OR REPLACE FUNCTION public.manual_rollback_revenue_share(p_share_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_admin_id uuid;
  v_admin_name text;
  v_admin_role text;
  v_admin_revenue_role text;
  v_target_share RECORD;
  v_share RECORD;
  v_fresh_balance numeric;
  v_new_balance numeric;
  v_tx_id uuid;
  v_reversed_count integer := 0;
BEGIN
  v_admin_id := auth.uid();
  IF v_admin_id IS NULL THEN
    RETURN json_build_object('success', false, 'error', 'Không xác định được danh tính người thực hiện');
  END IF;

  SELECT COALESCE(NULLIF(trim(full_name), ''), email, 'Admin'), role, revenue_role
  INTO v_admin_name, v_admin_role, v_admin_revenue_role
  FROM public.profiles
  WHERE id = v_admin_id;

  IF COALESCE(v_admin_revenue_role, '') != 'super_admin' AND COALESCE(v_admin_role, '') != 'admin' THEN
    RETURN json_build_object('success', false, 'error', 'Chỉ Super Admin mới được thực hiện thu hồi thủ công');
  END IF;

  SELECT * INTO v_target_share
  FROM public.product_revenue_shares
  WHERE id = p_share_id AND status = 'completed'
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN json_build_object('success', false, 'error', 'Không tìm thấy giao dịch chia tiền hợp lệ hoặc giao dịch đã bị đảo ngược');
  END IF;

  FOR v_share IN
    SELECT s.*, p.full_name as recipient_name
    FROM public.product_revenue_shares s
    JOIN public.profiles p ON p.id = s.recipient_id
    WHERE s.status = 'completed'
      AND (
        (v_target_share.batch_id IS NOT NULL AND s.batch_id = v_target_share.batch_id)
        OR (v_target_share.batch_id IS NULL AND s.id = p_share_id)
      )
    ORDER BY s.id
    FOR UPDATE OF s
  LOOP
    -- Lock recipient profile freshly to get exact balance_before/after
    SELECT COALESCE(balance, 0) INTO v_fresh_balance
    FROM public.profiles
    WHERE id = v_share.recipient_id
    FOR UPDATE;

    v_new_balance := ROUND(v_fresh_balance - v_share.amount, 0);

    UPDATE public.product_revenue_shares
    SET status = 'reversed'
    WHERE id = v_share.id;

    UPDATE public.profiles
    SET balance = v_new_balance
    WHERE id = v_share.recipient_id;

    INSERT INTO public.wallet_transactions (
      user_id,
      type,
      amount,
      balance_before,
      balance_after,
      related_order_id,
      note
    ) VALUES (
      v_share.recipient_id,
      'revenue_share_reversal',
      -v_share.amount,
      v_fresh_balance,
      v_new_balance,
      NULL,
      CASE
        WHEN v_share.amount < 0 THEN 'Hoàn tiền chia sẻ chi phí sản phẩm thủ công ' || v_share.product_name_snapshot || ' bởi Super Admin ' || v_admin_name || ': +' || to_char(ABS(v_share.amount), 'FM999,999,999') || 'đ (Đơn ' || v_share.order_code_snapshot || ')'
        ELSE 'Thu hồi tiền bán/chia sẻ sản phẩm thủ công ' || v_share.product_name_snapshot || ' bởi Super Admin ' || v_admin_name || ': -' || to_char(ABS(v_share.amount), 'FM999,999,999') || 'đ (Đơn ' || v_share.order_code_snapshot || ')'
      END
    ) RETURNING id INTO v_tx_id;

    INSERT INTO public.product_revenue_shares (
      order_item_id,
      rule_id,
      recipient_id,
      amount,
      percentage,
      status,
      wallet_transaction_id,
      order_code_snapshot,
      product_name_snapshot,
      admin_name_snapshot,
      recipient_name_snapshot,
      batch_id
    ) VALUES (
      v_share.order_item_id,
      v_share.rule_id,
      v_share.recipient_id,
      -v_share.amount,
      v_share.percentage,
      'reversed',
      v_tx_id,
      v_share.order_code_snapshot,
      v_share.product_name_snapshot,
      v_admin_name,
      COALESCE(v_share.recipient_name, v_share.recipient_name_snapshot),
      v_share.batch_id
    );

    v_reversed_count := v_reversed_count + 1;
  END LOOP;

  RETURN json_build_object('success', true, 'reversed_count', v_reversed_count);
EXCEPTION WHEN OTHERS THEN
  RETURN json_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 10. Fix process_order_revenue_sharing (admin/service check, reset v_total_shared_amount per item, fresh FOR UPDATE balance lock, skip deleted users)
CREATE OR REPLACE FUNCTION public.process_order_revenue_sharing(p_order_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_jwt_role text;
  v_caller_id uuid;
  v_caller_role text;
  v_caller_rev_role text;
  v_admin_id uuid;
  v_admin_name text;
  v_order_status text;
  v_order_code text;
  v_total_amount numeric(12,2);
  v_discount_amount numeric(12,2);
  v_order_item RECORD;
  v_rule RECORD;
  v_recipient RECORD;
  v_allocated_discount numeric(12,2);
  v_net_amount numeric(12,2);
  v_share_amount numeric(12,2);
  v_recipient_count integer;
  v_total_rule_fixed numeric(12,2);
  v_tx_id uuid;
  v_shared_count integer := 0;
  v_total_shared_amount numeric(12,2) := 0;
  v_recipient_name text;
  v_product_name text;
  v_method_desc text;
  v_activity_desc text;
  v_fresh_balance numeric;
  v_new_balance numeric;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN json_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role, revenue_role INTO v_caller_role, v_caller_rev_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' AND COALESCE(v_caller_rev_role, '') NOT IN ('super_admin', 'revenue_manager') THEN
      RETURN json_build_object('success', false, 'error', 'Chỉ Admin mới có quyền chạy chia tiền');
    END IF;
  END IF;

  SELECT status, order_code, total_amount, discount_amount
  INTO v_order_status, v_order_code, v_total_amount, v_discount_amount
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN json_build_object('success', false, 'error', 'Không tìm thấy đơn hàng');
  END IF;

  IF v_order_status != 'completed' THEN
    RETURN json_build_object('success', false, 'error', 'Đơn hàng chưa hoàn thành');
  END IF;

  v_admin_id := v_caller_id;
  IF v_admin_id IS NULL THEN
    SELECT id, full_name INTO v_admin_id, v_admin_name
    FROM public.profiles
    WHERE role = 'admin'
    LIMIT 1;
  ELSE
    SELECT full_name INTO v_admin_name
    FROM public.profiles
    WHERE id = v_admin_id;
  END IF;

  IF v_admin_name IS NULL THEN
    v_admin_name := 'Hệ thống';
  END IF;

  FOR v_order_item IN
    SELECT oi.id, oi.product_id, oi.variant_id, oi.product_name, oi.product_price, oi.quantity, oi.subtotal, p.name as raw_product_name
    FROM public.order_items oi
    LEFT JOIN public.products p ON p.id = oi.product_id
    WHERE oi.order_id = p_order_id
    FOR UPDATE OF oi
  LOOP
    v_total_shared_amount := 0;
    v_product_name := COALESCE(v_order_item.raw_product_name, v_order_item.product_name);
    v_rule := NULL;

    IF v_order_item.variant_id IS NOT NULL THEN
      SELECT * INTO v_rule
      FROM public.product_revenue_rules
      WHERE variant_id = v_order_item.variant_id
        AND status = 'active'
        AND approved_by IS NOT NULL
        AND deleted_at IS NULL
        AND (start_date IS NULL OR start_date <= now())
        AND (end_date IS NULL OR end_date >= now());
    END IF;

    IF v_rule IS NULL THEN
      SELECT * INTO v_rule
      FROM public.product_revenue_rules
      WHERE product_id = v_order_item.product_id
        AND status = 'active'
        AND approved_by IS NOT NULL
        AND deleted_at IS NULL
        AND (start_date IS NULL OR start_date <= now())
        AND (end_date IS NULL OR end_date >= now());
    END IF;

    IF v_rule IS NULL THEN
      CONTINUE;
    END IF;

    PERFORM 1
    FROM public.product_revenue_shares
    WHERE order_item_id = v_order_item.id AND status = 'completed';

    IF FOUND THEN
      CONTINUE;
    END IF;

    IF v_total_amount > 0 THEN
      v_allocated_discount := COALESCE(v_discount_amount, 0) * (v_order_item.subtotal / v_total_amount);
    ELSE
      v_allocated_discount := 0;
    END IF;

    v_net_amount := v_order_item.subtotal - v_allocated_discount;
    IF v_net_amount <= 0 THEN
      CONTINUE;
    END IF;

    SELECT COUNT(*) INTO v_recipient_count
    FROM public.product_revenue_recipients pr
    JOIN public.profiles p ON p.id = pr.user_id
    WHERE pr.rule_id = v_rule.id
      AND COALESCE(p.email, '') NOT ILIKE '%@deleted.local';

    IF v_recipient_count = 0 THEN
      CONTINUE;
    END IF;

    IF v_rule.sharing_method = 'fixed' THEN
      SELECT SUM(pr.fixed_amount) INTO v_total_rule_fixed
      FROM public.product_revenue_recipients pr
      JOIN public.profiles p ON p.id = pr.user_id
      WHERE pr.rule_id = v_rule.id
        AND COALESCE(p.email, '') NOT ILIKE '%@deleted.local';

      IF (v_total_rule_fixed * v_order_item.quantity) > v_net_amount THEN
        RAISE EXCEPTION 'Tổng tiền chia cố định (%) vượt quá số tiền thực nhận (%) của sản phẩm % (Đơn %)',
          (v_total_rule_fixed * v_order_item.quantity), v_net_amount, v_product_name, v_order_code;
      END IF;
    END IF;

    FOR v_recipient IN
      SELECT pr.user_id, pr.percentage, pr.fixed_amount
      FROM public.product_revenue_recipients pr
      JOIN public.profiles p ON p.id = pr.user_id
      WHERE pr.rule_id = v_rule.id
        AND COALESCE(p.email, '') NOT ILIKE '%@deleted.local'
      ORDER BY pr.user_id
    LOOP
      IF v_rule.sharing_method = 'equal' THEN
        v_share_amount := v_net_amount / v_recipient_count;
      ELSIF v_rule.sharing_method = 'percentage' THEN
        v_share_amount := v_net_amount * (v_recipient.percentage / 100.0);
      ELSIF v_rule.sharing_method = 'fixed' THEN
        v_share_amount := v_recipient.fixed_amount * v_order_item.quantity;
      END IF;

      v_share_amount := ROUND(v_share_amount, 0);
      IF v_share_amount <= 0 THEN
        CONTINUE;
      END IF;

      -- Fresh FOR UPDATE lock per item & recipient so multi-item orders never log stale balance_before
      SELECT COALESCE(balance, 0), COALESCE(full_name, 'Thành viên')
      INTO v_fresh_balance, v_recipient_name
      FROM public.profiles
      WHERE id = v_recipient.user_id
      FOR UPDATE;

      v_new_balance := v_fresh_balance - v_share_amount;

      UPDATE public.profiles
      SET balance = v_new_balance
      WHERE id = v_recipient.user_id;

      INSERT INTO public.wallet_transactions (
        user_id, type, amount, balance_before, balance_after, related_order_id, note
      ) VALUES (
        v_recipient.user_id,
        'revenue_share',
        -v_share_amount,
        v_fresh_balance,
        v_new_balance,
        p_order_id,
        CASE
          WHEN v_rule.sharing_method = 'percentage' THEN 'Trừ tiền chia sẻ ' || v_recipient.percentage || '% chi phí sản phẩm ' || v_product_name || ': -' || to_char(v_share_amount, 'FM999,999,999') || 'đ (Đơn ' || v_order_code || ')'
          ELSE 'Trừ tiền chia sẻ chi phí sản phẩm ' || v_product_name || ': -' || to_char(v_share_amount, 'FM999,999,999') || 'đ (Đơn ' || v_order_code || ')'
        END
      ) RETURNING id INTO v_tx_id;

      INSERT INTO public.notifications (
        user_id, title, message, type, is_read, link
      ) VALUES (
        v_recipient.user_id,
        'Chia sẻ chi phí sản phẩm',
        CASE
          WHEN v_rule.sharing_method = 'percentage' THEN 'Tài khoản bị khấu trừ ' || v_recipient.percentage || '% chi phí sản phẩm ' || v_product_name || ': -' || to_char(v_share_amount, 'FM999,999,999') || 'đ'
          ELSE 'Tài khoản bị khấu trừ chi phí sản phẩm ' || v_product_name || ': -' || to_char(v_share_amount, 'FM999,999,999') || 'đ'
        END,
        'revenue_share',
        false,
        '/tai-khoan/chia-tien'
      );

      INSERT INTO public.product_revenue_shares (
        order_item_id, rule_id, recipient_id, amount, percentage, status,
        wallet_transaction_id, order_code_snapshot, product_name_snapshot,
        admin_name_snapshot, recipient_name_snapshot
      ) VALUES (
        v_order_item.id,
        v_rule.id,
        v_recipient.user_id,
        -v_share_amount,
        CASE
          WHEN v_rule.sharing_method = 'percentage' THEN v_recipient.percentage
          WHEN v_rule.sharing_method = 'equal' THEN ROUND(100.0 / v_recipient_count, 2)
          ELSE null
        END,
        'completed',
        v_tx_id,
        v_order_code,
        v_product_name,
        v_admin_name,
        v_recipient_name
      );

      v_total_shared_amount := v_total_shared_amount + v_share_amount;
    END LOOP;

    v_shared_count := v_shared_count + 1;

    v_method_desc := CASE
      WHEN v_rule.sharing_method = 'equal' THEN 'chia đều'
      WHEN v_rule.sharing_method = 'percentage' THEN 'chia theo tỷ lệ %'
      WHEN v_rule.sharing_method = 'fixed' THEN 'chia tiền cố định'
    END;

    v_activity_desc := 'Admin ' || v_admin_name || ' đã khấu trừ chia sẻ chi phí sản phẩm ' || v_product_name || ' cho ' || v_recipient_count || ' người (' || v_method_desc || '). Tổng tiền khấu trừ: -' || to_char(v_total_shared_amount, 'FM999,999,999') || 'đ.';

    INSERT INTO public.revenue_share_activities (
      admin_name, product_name, recipients_count, total_amount, description
    ) VALUES (
      v_admin_name, v_product_name, v_recipient_count, v_total_shared_amount, v_activity_desc
    );

    INSERT INTO public.admin_logs (
      admin_id, action, target_table, target_id, metadata
    ) VALUES (
      COALESCE(v_caller_id, v_admin_id),
      'share_revenue',
      'orders',
      p_order_id,
      json_build_object(
        'order_code', v_order_code,
        'product_name', v_product_name,
        'total_shared_amount', v_total_shared_amount,
        'recipients_count', v_recipient_count
      )
    );
  END LOOP;

  RETURN json_build_object('success', true, 'shared_items', v_shared_count);
EXCEPTION WHEN OTHERS THEN
  RETURN json_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 11. Fix reverse_order_revenue_sharing (admin/service check + fresh FOR UPDATE balance lock)
CREATE OR REPLACE FUNCTION public.reverse_order_revenue_sharing(p_order_id uuid)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_jwt_role text;
  v_caller_id uuid;
  v_caller_role text;
  v_caller_rev_role text;
  v_admin_id uuid;
  v_admin_name text;
  v_order_status text;
  v_order_code text;
  v_share RECORD;
  v_tx_id uuid;
  v_reversed_count integer := 0;
  v_fresh_balance numeric;
  v_new_balance numeric;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN json_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role, revenue_role INTO v_caller_role, v_caller_rev_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' AND COALESCE(v_caller_rev_role, '') NOT IN ('super_admin', 'revenue_manager') THEN
      RETURN json_build_object('success', false, 'error', 'Chỉ Admin mới có quyền hoàn/đảo chia tiền');
    END IF;
  END IF;

  SELECT status, order_code
  INTO v_order_status, v_order_code
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN json_build_object('success', false, 'error', 'Không tìm thấy đơn hàng');
  END IF;

  IF v_order_status != 'refunded' AND v_order_status != 'cancelled' THEN
    RETURN json_build_object('success', false, 'error', 'Đơn hàng chưa hoàn tiền hoặc hủy bỏ');
  END IF;

  v_admin_id := v_caller_id;
  IF v_admin_id IS NULL THEN
    SELECT id, full_name INTO v_admin_id, v_admin_name
    FROM public.profiles
    WHERE role = 'admin'
    LIMIT 1;
  ELSE
    SELECT full_name INTO v_admin_name
    FROM public.profiles
    WHERE id = v_admin_id;
  END IF;

  IF v_admin_name IS NULL THEN
    v_admin_name := 'Hệ thống';
  END IF;

  FOR v_share IN
    SELECT s.*, p.full_name as recipient_name
    FROM public.product_revenue_shares s
    JOIN public.order_items oi ON oi.id = s.order_item_id
    JOIN public.profiles p ON p.id = s.recipient_id
    WHERE oi.order_id = p_order_id AND s.status = 'completed'
    ORDER BY s.id
    FOR UPDATE OF s
  LOOP
    SELECT COALESCE(balance, 0) INTO v_fresh_balance
    FROM public.profiles
    WHERE id = v_share.recipient_id
    FOR UPDATE;

    v_new_balance := ROUND(v_fresh_balance - v_share.amount, 0);

    UPDATE public.product_revenue_shares
    SET status = 'reversed'
    WHERE id = v_share.id;

    UPDATE public.profiles
    SET balance = v_new_balance
    WHERE id = v_share.recipient_id;

    INSERT INTO public.wallet_transactions (
      user_id, type, amount, balance_before, balance_after, related_order_id, note
    ) VALUES (
      v_share.recipient_id,
      'revenue_share_reversal',
      -v_share.amount,
      v_fresh_balance,
      v_new_balance,
      p_order_id,
      'Hoàn tiền chia sẻ chi phí sản phẩm ' || v_share.product_name_snapshot || ' do đơn hàng bị hoàn/hủy: +' || to_char(ABS(v_share.amount), 'FM999,999,999') || 'đ (Đơn ' || v_order_code || ')'
    ) RETURNING id INTO v_tx_id;

    INSERT INTO public.product_revenue_shares (
      order_item_id, rule_id, recipient_id, amount, percentage, status,
      wallet_transaction_id, order_code_snapshot, product_name_snapshot,
      admin_name_snapshot, recipient_name_snapshot
    ) VALUES (
      v_share.order_item_id,
      v_share.rule_id,
      v_share.recipient_id,
      -v_share.amount,
      v_share.percentage,
      'reversed',
      v_tx_id,
      v_order_code,
      v_share.product_name_snapshot,
      v_admin_name,
      v_share.recipient_name
    );

    INSERT INTO public.notifications (
      user_id, title, message, type, is_read, link
    ) VALUES (
      v_share.recipient_id,
      'Hoàn trả chi phí sản phẩm',
      'Đã hoàn lại tiền chia sẻ chi phí sản phẩm ' || v_share.product_name_snapshot || ' do đơn hàng bị hoàn tiền/hủy: +' || to_char(ABS(v_share.amount), 'FM999,999,999') || 'đ',
      'revenue_share',
      false,
      '/tai-khoan/chia-tien'
    );

    v_reversed_count := v_reversed_count + 1;
  END LOOP;

  INSERT INTO public.admin_logs (
    admin_id, action, target_table, target_id, metadata
  ) VALUES (
    COALESCE(v_caller_id, v_admin_id),
    'reverse_revenue',
    'orders',
    p_order_id,
    json_build_object(
      'order_code', v_order_code,
      'reversed_count', v_reversed_count
    )
  );

  RETURN json_build_object('success', true, 'reversed_items', v_reversed_count);
EXCEPTION WHEN OTHERS THEN
  RETURN json_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 12. New atomic RPC: cancel_and_refund_order (refunds buyer, reclaims seller earnings, restores stock, reverses revenue shares)
CREATE OR REPLACE FUNCTION public.cancel_and_refund_order(
  p_order_id uuid,
  p_new_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_caller_id uuid;
  v_caller_role text;
  v_jwt_role text;
  v_order RECORD;
  v_seller_order RECORD;
  v_item RECORD;
  v_buyer_balance numeric;
  v_seller_balance numeric;
  v_stock_before integer;
  v_stock_after integer;
BEGIN
  v_jwt_role := COALESCE(current_setting('request.jwt.claim.role', true), '');
  v_caller_id := auth.uid();

  IF v_jwt_role <> 'service_role' THEN
    IF v_caller_id IS NULL THEN
      RETURN jsonb_build_object('success', false, 'error', 'Bạn chưa đăng nhập');
    END IF;
    SELECT role INTO v_caller_role FROM public.profiles WHERE id = v_caller_id;
    IF COALESCE(v_caller_role, '') <> 'admin' THEN
      RETURN jsonb_build_object('success', false, 'error', 'Chỉ Admin mới có quyền hủy hoặc hoàn tiền đơn hàng');
    END IF;
  END IF;

  IF p_new_status NOT IN ('cancelled', 'refunded') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Trạng thái hủy/hoàn tiền không hợp lệ');
  END IF;

  SELECT * INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Không tìm thấy đơn hàng');
  END IF;

  IF v_order.status IN ('cancelled', 'refunded') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Đơn hàng đã được hủy hoặc hoàn tiền trước đó');
  END IF;

  IF v_order.payment_status = 'paid' THEN
    -- 1. Refund buyer wallet
    IF COALESCE(v_order.final_amount, 0) > 0 THEN
      SELECT COALESCE(balance, 0) INTO v_buyer_balance
      FROM public.profiles
      WHERE id = v_order.user_id
      FOR UPDATE;

      IF FOUND THEN
        UPDATE public.profiles
        SET balance = v_buyer_balance + v_order.final_amount
        WHERE id = v_order.user_id;

        INSERT INTO public.wallet_transactions (
          user_id, type, amount, balance_before, balance_after, related_order_id, note
        ) VALUES (
          v_order.user_id,
          'refund',
          v_order.final_amount,
          v_buyer_balance,
          v_buyer_balance + v_order.final_amount,
          p_order_id,
          'Hoàn tiền đơn hàng #' || v_order.order_code
        );
      END IF;
    END IF;

    -- 2. Reclaim seller earnings from sellers who were paid directly into profiles.balance
    FOR v_seller_order IN
      SELECT *
      FROM public.seller_orders
      WHERE parent_order_id = p_order_id
        AND status NOT IN ('cancelled', 'refunded')
      ORDER BY id
      FOR UPDATE
    LOOP
      IF v_seller_order.payment_status = 'paid' AND COALESCE(v_seller_order.seller_earnings, 0) > 0 THEN
        SELECT COALESCE(balance, 0) INTO v_seller_balance
        FROM public.profiles
        WHERE id = v_seller_order.seller_id
        FOR UPDATE;

        IF FOUND THEN
          UPDATE public.profiles
          SET balance = v_seller_balance - v_seller_order.seller_earnings
          WHERE id = v_seller_order.seller_id;

          INSERT INTO public.wallet_transactions (
            user_id, type, amount, balance_before, balance_after, related_order_id, note
          ) VALUES (
            v_seller_order.seller_id,
            'refund',
            -v_seller_order.seller_earnings,
            v_seller_balance,
            v_seller_balance - v_seller_order.seller_earnings,
            p_order_id,
            'Thu hồi doanh thu do hủy/hoàn đơn hàng #' || v_order.order_code
          );
        END IF;
      END IF;

      UPDATE public.seller_orders
      SET status = p_new_status,
          payment_status = CASE WHEN payment_status = 'paid' THEN 'refunded' ELSE payment_status END,
          updated_at = NOW()
      WHERE id = v_seller_order.id;
    END LOOP;

    -- 3. Restore stock & log inventory return
    FOR v_item IN
      SELECT * FROM public.order_items WHERE order_id = p_order_id
    LOOP
      IF v_item.variant_id IS NOT NULL THEN
        SELECT stock INTO v_stock_before
        FROM public.product_variants
        WHERE id = v_item.variant_id
        FOR UPDATE;

        IF FOUND THEN
          v_stock_after := COALESCE(v_stock_before, 0) + COALESCE(v_item.quantity, 0);
          UPDATE public.product_variants SET stock = v_stock_after WHERE id = v_item.variant_id;

          INSERT INTO public.inventory_logs (product_id, variant_id, type, qty_before, qty_after, reason, created_by)
          VALUES (v_item.product_id, v_item.variant_id, 'IMPORT', COALESCE(v_stock_before, 0), v_stock_after, 'Hoàn kho do hủy/hoàn đơn #' || v_order.order_code, v_caller_id);
        END IF;
      ELSIF v_item.product_id IS NOT NULL THEN
        SELECT stock INTO v_stock_before
        FROM public.products
        WHERE id = v_item.product_id
        FOR UPDATE;

        IF FOUND THEN
          v_stock_after := COALESCE(v_stock_before, 0) + COALESCE(v_item.quantity, 0);
          UPDATE public.products SET stock = v_stock_after WHERE id = v_item.product_id;

          INSERT INTO public.inventory_logs (product_id, variant_id, type, qty_before, qty_after, reason, created_by)
          VALUES (v_item.product_id, NULL, 'IMPORT', COALESCE(v_stock_before, 0), v_stock_after, 'Hoàn kho do hủy/hoàn đơn #' || v_order.order_code, v_caller_id);
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- 4. Update order status & payment_status
  UPDATE public.orders
  SET status = p_new_status,
      payment_status = CASE WHEN payment_status = 'paid' THEN 'refunded' ELSE payment_status END,
      updated_at = NOW()
  WHERE id = p_order_id;

  -- 5. Reverse any completed product_revenue_shares associated with this order
  PERFORM public.reverse_order_revenue_sharing(p_order_id);

  RETURN jsonb_build_object('success', true);
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- 13. Privilege hardening: revoke anonymous/public EXECUTE on all financial RPCs, revoke legacy RPCs
REVOKE ALL ON FUNCTION public.approve_topup(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.checkout(uuid, text, numeric, numeric, numeric, text, text, text, text) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.approve_topup_request(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reject_topup_request(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.approve_withdrawal_request(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reject_withdrawal_request(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_wallet_withdrawal(numeric, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.atomic_c2c_checkout(uuid, text, jsonb, text, text, text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.execute_direct_cost_split(jsonb, text, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manual_rollback_revenue_share(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.process_order_revenue_sharing(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.reverse_order_revenue_sharing(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancel_and_refund_order(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.complete_seller_order(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.process_seller_payout(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.request_seller_withdrawal(numeric, text, text, text) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.approve_topup_request(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reject_topup_request(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.approve_withdrawal_request(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reject_withdrawal_request(uuid, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_wallet_withdrawal(numeric, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.atomic_c2c_checkout(uuid, text, jsonb, text, text, text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.execute_direct_cost_split(jsonb, text, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.manual_rollback_revenue_share(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.process_order_revenue_sharing(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reverse_order_revenue_sharing(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancel_and_refund_order(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.complete_seller_order(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.process_seller_payout(uuid, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.request_seller_withdrawal(numeric, text, text, text) TO authenticated, service_role;
