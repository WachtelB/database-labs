-- Процедура 1. Обработка покупки, начисление бонусов и обновление прогресса кампаний
CREATE OR REPLACE PROCEDURE process_loyalty_purchase(
    p_purchase_id BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMP := now()::timestamp;
    v_purchase Purchase%ROWTYPE;
    v_balance NUMERIC;
    v_tier_id INT;
    v_tier_threshold NUMERIC;
    v_rule RECORD;
    v_paid_bonuses NUMERIC;
    v_earned NUMERIC;
    v_app_id BIGINT;
    v_tx_id BIGINT;
    v_campaign RECORD;
    v_progress CampaignProgress%ROWTYPE;
    v_contribution NUMERIC;
    v_progress_value NUMERIC;
    v_already_awarded BOOLEAN;
BEGIN
    SELECT *
    INTO v_purchase
    FROM Purchase
    WHERE PurchaseID = p_purchase_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Покупка №% не найдена', p_purchase_id;
    END IF;

    IF v_purchase.Status <> 'Проведена' OR v_purchase.PurchaseDateTime > v_now THEN
        RAISE EXCEPTION 'Покупка №% должна быть проведена и иметь дату не позже текущей', p_purchase_id;
    END IF;

    SELECT CurrentBalance
    INTO v_balance
    FROM BonusAccount
    WHERE MemberID = v_purchase.MemberID
      AND Status = 'Открыт'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'У участника №% нет открытого бонусного счёта', v_purchase.MemberID;
    END IF;

    v_tier_id := get_member_tier_at(v_purchase.MemberID, v_purchase.PurchaseDateTime);

    SELECT ThresholdValue
    INTO v_tier_threshold
    FROM Tier
    WHERE TierID = v_tier_id;

    IF NOT EXISTS (
        SELECT 1
        FROM PurchaseRuleApplication a
        JOIN LoyaltyRule r ON r.RuleID = a.RuleID
        WHERE a.PurchaseID = v_purchase.PurchaseID
          AND r.OperationType = 'Начисление'
    ) AND NOT EXISTS (
        SELECT 1
        FROM BonusTransaction bt
        WHERE bt.PurchaseID = v_purchase.PurchaseID
          AND bt.OperationType = 'Начисление'
          AND bt.ProgressID IS NULL
    ) THEN
        SELECT r.RuleID, r.PercentageValue, r.LimitRestriction
        INTO v_rule
        FROM LoyaltyRule r
        JOIN PartnerContract c ON c.ContractID = r.ContractID
        JOIN Tier t ON t.TierID = r.TierID
        WHERE r.OperationType = 'Начисление'
          AND r.Status = 'Активно'
          AND t.ThresholdValue <= v_tier_threshold
          AND c.PartnerID = v_purchase.PartnerID
          AND c.Status IN ('Действует', 'Истек')
          AND c.StartDate <= v_purchase.PurchaseDateTime::date
          AND (c.EndDate IS NULL OR c.EndDate >= v_purchase.PurchaseDateTime::date)
          AND v_purchase.PurchaseDateTime BETWEEN r.StartDate AND r.EndDate
          AND v_purchase.Amount >= COALESCE(
              REPLACE(substring(LOWER(r.ApplicationConditions) FROM 'от\s+([0-9]+(?:[.,][0-9]+)?)\s*руб'), ',', '.')::NUMERIC,
              0
          )
        ORDER BY (r.TierID = v_tier_id) DESC, t.ThresholdValue DESC, r.Priority, r.RuleID
        LIMIT 1;

        IF FOUND THEN
            SELECT COALESCE(SUM(-bt.BonusAmount), 0)
            INTO v_paid_bonuses
            FROM BonusTransaction bt
            WHERE bt.PurchaseID = v_purchase.PurchaseID
              AND (bt.OperationType = 'Списание' OR (bt.OperationType = 'Сторно' AND bt.BonusAmount > 0));

            v_earned := LEAST(
                v_rule.LimitRestriction,
                ROUND(GREATEST(v_purchase.Amount - GREATEST(v_paid_bonuses, 0), 0) * v_rule.PercentageValue / 100, 2)
            );

            INSERT INTO PurchaseRuleApplication (PurchaseID, RuleID, CalculatedBonus, AppliedAt)
            VALUES (v_purchase.PurchaseID, v_rule.RuleID, v_earned, v_now)
            RETURNING RuleApplicationID INTO v_app_id;

            IF v_earned > 0 THEN
                v_balance := v_balance + v_earned;

                UPDATE BonusAccount
                SET CurrentBalance = v_balance
                WHERE MemberID = v_purchase.MemberID;

                INSERT INTO BonusTransaction (
                    MemberID, PurchaseID, PartnerID, RuleApplicationID,
                    OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter
                )
                VALUES (
                    v_purchase.MemberID, v_purchase.PurchaseID, v_purchase.PartnerID, v_app_id,
                    v_now, 'Начисление', v_earned, 'Начисление по покупке', v_balance
                )
                RETURNING TransactionID INTO v_tx_id;

                INSERT INTO BonusLot (
                    TransactionID, MemberID, InitialAmount, RemainingAmount,
                    AccrualDate, ExpirationDate, AccrualBasis
                )
                VALUES (
                    v_tx_id, v_purchase.MemberID, v_earned, v_earned,
                    v_now, v_now + INTERVAL '120 days', 'Начисление по покупке'
                );
            END IF;
        END IF;
    END IF;

    FOR v_campaign IN
        SELECT c.CampaignID, c.StartDate, c.EndDate, c.RewardAmount,
               cp.Measure, cp.TargetValue, cp.RewardLifetimeDays
        FROM Campaign c
        JOIN CampaignPolicy cp ON cp.CampaignID = c.CampaignID
        WHERE c.Status IN ('Активна', 'Завершена')
          AND v_purchase.PurchaseDateTime BETWEEN c.StartDate AND c.EndDate
          AND (cp.PartnerID IS NULL OR cp.PartnerID = v_purchase.PartnerID)
        ORDER BY c.CampaignID
    LOOP
        INSERT INTO CampaignProgress (MemberID, CampaignID, TargetValue, UpdatedAt)
        VALUES (v_purchase.MemberID, v_campaign.CampaignID, v_campaign.TargetValue, v_now)
        ON CONFLICT (MemberID, CampaignID) DO NOTHING;

        SELECT *
        INTO v_progress
        FROM CampaignProgress
        WHERE MemberID = v_purchase.MemberID
          AND CampaignID = v_campaign.CampaignID
        FOR UPDATE;

        v_contribution := CASE WHEN v_campaign.Measure = 'Сумма' THEN v_purchase.Amount ELSE 1 END;

        IF v_campaign.Measure <> 'Партнёры' OR NOT EXISTS (
            SELECT 1
            FROM CampaignProgressEvent e
            JOIN Purchase p ON p.PurchaseID = e.PurchaseID
            WHERE e.ProgressID = v_progress.ProgressID
              AND p.PartnerID = v_purchase.PartnerID
              AND p.Status = 'Проведена'
              AND p.PurchaseDateTime BETWEEN v_campaign.StartDate AND v_campaign.EndDate
        ) THEN
            INSERT INTO CampaignProgressEvent (
                PurchaseID, ProgressID, ExternalEventCode, EventDateTime, ContributionAmount
            )
            VALUES (
                v_purchase.PurchaseID, v_progress.ProgressID,
                'EVT-' || v_progress.ProgressID || '-' || v_purchase.PurchaseID,
                v_purchase.PurchaseDateTime, v_contribution
            )
            ON CONFLICT (ProgressID, PurchaseID) DO NOTHING;
        END IF;

        SELECT CASE
                   WHEN v_campaign.Measure = 'Партнёры' THEN COUNT(DISTINCT p.PartnerID)::NUMERIC
                   ELSE COALESCE(SUM(e.ContributionAmount), 0)
               END
        INTO v_progress_value
        FROM CampaignProgressEvent e
        JOIN Purchase p ON p.PurchaseID = e.PurchaseID
        WHERE e.ProgressID = v_progress.ProgressID
          AND p.Status = 'Проведена'
          AND p.PurchaseDateTime BETWEEN v_campaign.StartDate AND v_campaign.EndDate;

        v_already_awarded := (v_progress.Status = 'Вознаграждено') OR EXISTS (
            SELECT 1
            FROM BonusTransaction bt
            WHERE bt.ProgressID = v_progress.ProgressID
              AND bt.OperationType = 'Начисление'
              AND bt.BonusAmount > 0
        );

        IF NOT v_already_awarded AND v_progress_value >= v_progress.TargetValue THEN
            v_balance := v_balance + v_campaign.RewardAmount;

            UPDATE BonusAccount
            SET CurrentBalance = v_balance
            WHERE MemberID = v_purchase.MemberID;

            INSERT INTO BonusTransaction (
                MemberID, ProgressID, OperationDateTime, OperationType,
                BonusAmount, Reason, BalanceAfter
            )
            VALUES (
                v_purchase.MemberID, v_progress.ProgressID, v_now, 'Начисление',
                v_campaign.RewardAmount, 'Награда за кампанию', v_balance
            )
            RETURNING TransactionID INTO v_tx_id;

            INSERT INTO BonusLot (
                TransactionID, MemberID, InitialAmount, RemainingAmount,
                AccrualDate, ExpirationDate, AccrualBasis
            )
            VALUES (
                v_tx_id, v_purchase.MemberID, v_campaign.RewardAmount, v_campaign.RewardAmount,
                v_now, v_now + MAKE_INTERVAL(days => v_campaign.RewardLifetimeDays), 'Награда за кампанию'
            );

            v_already_awarded := TRUE;
        END IF;

        UPDATE CampaignProgress
        SET CurrentValue = v_progress_value,
            Status = CASE WHEN v_already_awarded THEN 'Вознаграждено' ELSE 'В процессе' END,
            UpdatedAt = v_now
        WHERE ProgressID = v_progress.ProgressID;
    END LOOP;
END;
$$;

-- Процедура 2. Списание бонусов у партнёра по ближайшему сроку сгорания лотов
CREATE OR REPLACE PROCEDURE redeem_loyalty_bonuses(
    p_member_id BIGINT,
    p_partner_id BIGINT,
    p_amount NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_now TIMESTAMP := now()::timestamp;
    v_balance NUMERIC;
    v_tier_id INT;
    v_tier_threshold NUMERIC;
    v_rule RECORD;
    v_available NUMERIC;
    v_tx_id BIGINT;
    v_lot RECORD;
    v_remaining NUMERIC := p_amount;
    v_from_lot NUMERIC;
BEGIN
    IF p_amount IS NULL OR p_amount <= 0 OR p_amount <> ROUND(p_amount, 2) THEN
        RAISE EXCEPTION 'Количество бонусов должно быть положительным числом с точностью до сотых, получено: %', p_amount;
    END IF;

    SELECT CurrentBalance
    INTO v_balance
    FROM BonusAccount
    WHERE MemberID = p_member_id
      AND Status = 'Открыт'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'У участника №% нет открытого бонусного счёта', p_member_id;
    END IF;

    v_tier_id := get_member_tier_at(p_member_id, v_now);

    SELECT ThresholdValue
    INTO v_tier_threshold
    FROM Tier
    WHERE TierID = v_tier_id;

    SELECT r.PercentageValue, r.LimitRestriction
    INTO v_rule
    FROM LoyaltyRule r
    JOIN PartnerContract c ON c.ContractID = r.ContractID
    JOIN Partner p ON p.PartnerID = c.PartnerID
    JOIN Tier t ON t.TierID = r.TierID
    WHERE c.PartnerID = p_partner_id
      AND p.Status = 'Активен'
      AND c.Status = 'Действует'
      AND c.StartDate <= v_now::date
      AND (c.EndDate IS NULL OR c.EndDate >= v_now::date)
      AND r.Status = 'Активно'
      AND r.OperationType = 'Списание'
      AND t.ThresholdValue <= v_tier_threshold
      AND v_now BETWEEN r.StartDate AND r.EndDate
    ORDER BY (r.TierID = v_tier_id) DESC, t.ThresholdValue DESC, r.Priority, r.RuleID
    LIMIT 1;

    IF NOT FOUND OR v_rule.PercentageValue = 0 THEN
        RAISE EXCEPTION 'У партнёра №% нет действующего правила списания для участника №%',
            p_partner_id, p_member_id;
    END IF;

    IF p_amount > v_rule.LimitRestriction THEN
        RAISE EXCEPTION 'Лимит списания у партнёра №%: % бонусов. Запрошено: %',
            p_partner_id, v_rule.LimitRestriction, p_amount;
    END IF;

    SELECT LEAST(v_balance, COALESCE(SUM(RemainingAmount), 0.00))
    INTO v_available
    FROM BonusLot
    WHERE MemberID = p_member_id
      AND RemainingAmount > 0
      AND AccrualDate <= v_now
      AND ExpirationDate > v_now;

    IF p_amount > v_available THEN
        RAISE EXCEPTION 'У участника №% доступно % бонусов. Запрошено: %',
            p_member_id, v_available, p_amount;
    END IF;

    INSERT INTO BonusTransaction (
        MemberID, PartnerID, OperationDateTime, OperationType,
        BonusAmount, Reason, BalanceAfter
    )
    VALUES (
        p_member_id, p_partner_id, v_now, 'Списание',
        -p_amount, 'Оплата бонусами', v_balance - p_amount
    )
    RETURNING TransactionID INTO v_tx_id;

    FOR v_lot IN
        SELECT LotID, RemainingAmount
        FROM BonusLot
        WHERE MemberID = p_member_id
          AND RemainingAmount > 0
          AND AccrualDate <= v_now
          AND ExpirationDate > v_now
        ORDER BY ExpirationDate, AccrualDate, LotID
        FOR UPDATE
    LOOP
        EXIT WHEN v_remaining = 0;

        v_from_lot := LEAST(v_remaining, v_lot.RemainingAmount);

        INSERT INTO LotDeduction (
            TransactionID, LotID, DocumentNumber, DeductionDateTime,
            DeductedAmount, Reason, Responsible
        )
        VALUES (
            v_tx_id, v_lot.LotID, 'REDEEM-' || v_tx_id || '-' || v_lot.LotID,
            v_now, v_from_lot, 'Оплата бонусами', 'Система (ближайшее сгорание)'
        );

        v_remaining := v_remaining - v_from_lot;
    END LOOP;

    IF v_remaining > 0 THEN
        RAISE EXCEPTION 'У участника №% доступно % бонусов. Запрошено: %',
            p_member_id, p_amount - v_remaining, p_amount;
    END IF;

    UPDATE BonusAccount
    SET CurrentBalance = v_balance - p_amount
    WHERE MemberID = p_member_id;
END;
$$;