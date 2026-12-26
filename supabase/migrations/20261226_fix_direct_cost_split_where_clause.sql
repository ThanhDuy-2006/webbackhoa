-- Fix pg_safeupdate error: "UPDATE requires a WHERE clause" in public.execute_direct_cost_split
-- Also drop temp tables if they already exist in the current pooled session before recreating them.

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

  DROP TABLE IF EXISTS pg_temp.tmp_split_recipients;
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

  DROP TABLE IF EXISTS pg_temp.tmp_split_sellers;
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
    SET share_amount = FLOOR((v_total_net_amount * percentage) / 100.0)
    WHERE seq > 0;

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
    UPDATE tmp_split_recipients
    SET share_amount = ROUND(fixed_amount, 0)
    WHERE seq > 0;
  ELSE
    -- equal
    UPDATE tmp_split_recipients
    SET share_amount = FLOOR(v_total_net_amount / v_recipient_count)
    WHERE seq > 0;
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

REVOKE ALL ON FUNCTION public.execute_direct_cost_split(jsonb, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.execute_direct_cost_split(jsonb, text, jsonb) TO authenticated, service_role;
