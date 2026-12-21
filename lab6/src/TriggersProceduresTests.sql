BEGIN;

CREATE TEMP TABLE test_results (
    test_no INT PRIMARY KEY,
    object_name TEXT NOT NULL,
    test_type TEXT NOT NULL,
    expected TEXT NOT NULL,
    actual TEXT NOT NULL,
    passed BOOLEAN NOT NULL
) ON COMMIT DROP;

DO $$
DECLARE
    v_now TIMESTAMP := now()::timestamp;
    v_suffix TEXT := txid_current()::text;
    v_base_tier INT;
    v_gold_tier INT;
    v_member_id BIGINT;
    v_other_member_id BIGINT;
    v_hist_member_id BIGINT;
    v_camp_member_id BIGINT;
    v_issuer_id BIGINT;
    v_acceptor_id BIGINT;
    v_hist_partner_id BIGINT;
    v_issuer_contract BIGINT;
    v_acceptor_contract BIGINT;
    v_hist_contract BIGINT;
    v_campaign_id BIGINT;
    v_partners_campaign_id BIGINT;
    v_purchase_1 BIGINT;
    v_purchase_2 BIGINT;
    v_purchase_cancelled BIGINT;
    v_purchase_future BIGINT;
    v_purchase_frozen BIGINT;
    v_p_old_tier BIGINT;
    v_p_fallback BIGINT;
    v_p_below_min BIGINT;
    v_p_exact_min BIGINT;
    v_p_partial BIGINT;
    v_p_cp1 BIGINT;
    v_p_cp2 BIGINT;
    v_p_cp3 BIGINT;
    v_debit_id BIGINT;
    v_debit_at TIMESTAMP;
    v_accrual_tx_id BIGINT;
    v_expire_tx_id BIGINT;
    v_expire_deduction BIGINT;
    v_short_deduction BIGINT;
    v_long_deduction BIGINT;
    v_lot_test BIGINT;
    v_lot_accrual TIMESTAMP;
    v_lot_exp TIMESTAMP;
    v_lot_transfer BIGINT;
    v_zero_lot BIGINT;
    v_limit_lot BIGINT;
    v_expired_lot BIGINT;
    v_foreign_lot BIGINT;
    v_tx_tmp BIGINT;
    v_temp_draft_id BIGINT;
    v_approved_id BIGINT;
    v_draft_id BIGINT;
    v_closed_id BIGINT;
    v_batch_tx BIGINT;
    v_batch_draft_1 BIGINT;
    v_batch_draft_2 BIGINT;
    v_balance NUMERIC;
    v_restored NUMERIC;
    v_val_1 NUMERIC;
    v_val_2 NUMERIC;
    v_accruals TEXT;
    v_allocations TEXT;
    v_cnt BIGINT;
    v_award_ok BOOLEAN;
    v_status TEXT;
    v_ok_1 BOOLEAN;
    v_ok_2 BOOLEAN;
    v_ok_3 BOOLEAN;
    v_ok_4 BOOLEAN;
    v_ok_5 BOOLEAN;
    v_rejected BOOLEAN;
    v_err TEXT;
BEGIN
    INSERT INTO Tier (TierName, ThresholdValue, AccrualRate, Privileges)
    VALUES
        ('Базовый', 0, 1.00, 'Стандартное начисление'),
        ('Золотой', 50000, 1.50, 'Повышенное начисление')
    ON CONFLICT (TierName) DO NOTHING;

    SELECT TierID INTO v_base_tier FROM Tier WHERE TierName = 'Базовый';
    SELECT TierID INTO v_gold_tier FROM Tier WHERE TierName = 'Золотой';

    INSERT INTO Member (FullName, Email, Phone, RegistrationDate)
    VALUES ('Тестовый участник 1', 'test1-' || v_suffix || '@example.ru', '+79991' || RIGHT(v_suffix, 6), v_now::date - 60)
    RETURNING MemberID INTO v_member_id;

    INSERT INTO Member (FullName, Email, Phone, RegistrationDate)
    VALUES ('Тестовый участник 2', 'test2-' || v_suffix || '@example.ru', '+79992' || RIGHT(v_suffix, 6), v_now::date - 60)
    RETURNING MemberID INTO v_other_member_id;

    INSERT INTO Member (FullName, Email, Phone, RegistrationDate, CurrentTierName)
    VALUES ('Участник с историей уровня', 'test3-' || v_suffix || '@example.ru', '+79993' || RIGHT(v_suffix, 6), v_now::date - 60, 'Золотой')
    RETURNING MemberID INTO v_hist_member_id;

    INSERT INTO Member (FullName, Email, Phone, RegistrationDate)
    VALUES ('Участник кампании партнёров', 'test4-' || v_suffix || '@example.ru', '+79994' || RIGHT(v_suffix, 6), v_now::date - 60)
    RETURNING MemberID INTO v_camp_member_id;

    INSERT INTO BonusAccount (MemberID, OpenedDate) VALUES
        (v_member_id, v_now - INTERVAL '60 days'),
        (v_other_member_id, v_now - INTERVAL '60 days'),
        (v_hist_member_id, v_now - INTERVAL '60 days'),
        (v_camp_member_id, v_now - INTERVAL '60 days');

    INSERT INTO MemberTierHistory (MemberID, StartDate, TierID, EndDate, PreviousTierValue, Responsible) VALUES
        (v_hist_member_id, v_now - INTERVAL '60 days', v_base_tier, v_now - INTERVAL '10 days', NULL, 'Система'),
        (v_hist_member_id, v_now - INTERVAL '9 days', v_gold_tier, NULL, 'Базовый', 'Пересчет');

    INSERT INTO Partner (PartnerName, RegNumber, LegalDetails, ContactInfo, CooperationTerms)
    VALUES ('Тест-Кофейня', 'T86-A-' || v_suffix, 'Реквизиты А', 'a@test.ru', '1 бонус = 1 рубль')
    RETURNING PartnerID INTO v_issuer_id;

    INSERT INTO Partner (PartnerName, RegNumber, LegalDetails, ContactInfo, CooperationTerms)
    VALUES ('Тест-Книжный', 'T86-B-' || v_suffix, 'Реквизиты Б', 'b@test.ru', '1 бонус = 1 рубль')
    RETURNING PartnerID INTO v_acceptor_id;

    INSERT INTO Partner (PartnerName, RegNumber, LegalDetails, ContactInfo, CooperationTerms)
    VALUES ('Тест-Спорт', 'T86-C-' || v_suffix, 'Реквизиты В', 'c@test.ru', '1 бонус = 1 рубль')
    RETURNING PartnerID INTO v_hist_partner_id;

    INSERT INTO PartnerContract (ContractNumber, PartnerID, SignDate, StartDate, MainTerms)
    VALUES ('T86-A-' || v_suffix, v_issuer_id, v_now::date - 60, v_now::date - 60, 'Тестовый договор А')
    RETURNING ContractID INTO v_issuer_contract;

    INSERT INTO PartnerContract (ContractNumber, PartnerID, SignDate, StartDate, MainTerms)
    VALUES ('T86-B-' || v_suffix, v_acceptor_id, v_now::date - 60, v_now::date - 60, 'Тестовый договор Б')
    RETURNING ContractID INTO v_acceptor_contract;

    INSERT INTO PartnerContract (ContractNumber, PartnerID, SignDate, StartDate, MainTerms)
    VALUES ('T86-C-' || v_suffix, v_hist_partner_id, v_now::date - 60, v_now::date - 60, 'Тестовый договор В')
    RETURNING ContractID INTO v_hist_contract;

    INSERT INTO LoyaltyRule (
        RuleCode, TierID, ContractID, RuleName, OperationType, PurchaseCategories,
        ApplicationConditions, PercentageValue, LimitRestriction, Priority, StartDate, EndDate
    ) VALUES
        ('T86-EARN1-' || v_suffix, v_base_tier, v_issuer_contract, 'Основное начисление', 'Начисление',
         'Все', 'Любая сумма', 10, 40, 1, v_now - INTERVAL '60 days', v_now + INTERVAL '30 days'),
        ('T86-EARN2-' || v_suffix, v_base_tier, v_issuer_contract, 'Вторичное начисление', 'Начисление',
         'Все', 'Любая сумма', 20, 200, 2, v_now - INTERVAL '60 days', v_now + INTERVAL '30 days'),
        ('T86-REDEEM-' || v_suffix, v_base_tier, v_acceptor_contract, 'Списание бонусов', 'Списание',
         'Все', 'Оплата бонусами', 30, 100, 1, v_now - INTERVAL '60 days', v_now + INTERVAL '30 days'),
        ('T86-HIST-BASE-' || v_suffix, v_base_tier, v_hist_contract, 'Базовое начисление 5%', 'Начисление',
         'Все', 'Чек от 300 руб.', 5, 1000, 1, v_now - INTERVAL '60 days', v_now + INTERVAL '30 days'),
        ('T86-HIST-GOLD-' || v_suffix, v_gold_tier, v_hist_contract, 'Золотое начисление 15%', 'Начисление',
         'Все', 'Чек от 300 руб.', 15, 1000, 1, v_now - INTERVAL '60 days', v_now + INTERVAL '30 days');

    INSERT INTO Campaign (CampaignName, StartDate, EndDate, ParticipationConditions, RewardAmount)
    VALUES ('Тест-кампания ' || v_suffix, v_now - INTERVAL '7 days', v_now + INTERVAL '7 days', '2 покупки в Тест-Кофейне', 25)
    RETURNING CampaignID INTO v_campaign_id;

    INSERT INTO CampaignPolicy (CampaignID, Measure, TargetValue, PartnerID)
    VALUES (v_campaign_id, 'Покупки', 2, v_issuer_id);

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-P1-' || v_suffix, v_member_id, v_issuer_id, v_now - INTERVAL '2 days', 500)
    RETURNING PurchaseID INTO v_purchase_1;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-P2-' || v_suffix, v_member_id, v_issuer_id, v_now - INTERVAL '1 day', 200)
    RETURNING PurchaseID INTO v_purchase_2;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount, Status)
    VALUES ('T86-PC-' || v_suffix, v_member_id, v_issuer_id, v_now - INTERVAL '1 hour', 300, 'Отменена')
    RETURNING PurchaseID INTO v_purchase_cancelled;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-PF-' || v_suffix, v_member_id, v_issuer_id, v_now + INTERVAL '1 day', 300)
    RETURNING PurchaseID INTO v_purchase_future;

    CALL process_loyalty_purchase(v_purchase_1);
    CALL process_loyalty_purchase(v_purchase_2);

    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_member_id;
    SELECT STRING_AGG(TO_CHAR(b.BonusAmount, 'FM9999999990.00'), ' + ' ORDER BY b.TransactionID)
    INTO v_accruals
    FROM BonusTransaction b
    JOIN BonusLot l ON l.TransactionID = b.TransactionID
    WHERE b.MemberID = v_member_id AND b.OperationType = 'Начисление';
    SELECT EXISTS (
        SELECT 1 FROM CampaignProgress
        WHERE MemberID = v_member_id AND CampaignID = v_campaign_id
          AND CurrentValue = 2 AND Status = 'Вознаграждено'
    ) INTO v_award_ok;

    SELECT MIN(TransactionID) INTO v_accrual_tx_id
    FROM BonusTransaction
    WHERE MemberID = v_member_id AND OperationType = 'Начисление';

    INSERT INTO test_results VALUES (
        1, 'Процедура 1', 'Позитивный / краевой',
        'Начисления 40.00 + 20.00 + 25.00, баланс 85.00, кампания вознаграждена',
        FORMAT('Начисления %s, баланс %s, вознаграждена: %s', v_accruals, v_balance, v_award_ok),
        v_accruals = '40.00 + 20.00 + 25.00' AND v_balance = 85 AND v_award_ok
    );

    CALL process_loyalty_purchase(v_purchase_1);
    CALL process_loyalty_purchase(v_purchase_2);

    SELECT COUNT(*) INTO v_cnt FROM BonusTransaction WHERE MemberID = v_member_id;
    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_member_id;

    INSERT INTO test_results VALUES (
        2, 'Процедура 1', 'Краевой',
        'Дубли не созданы: операций 3, баланс 85.00',
        FORMAT('Операций %s, баланс %s', v_cnt, v_balance),
        v_cnt = 3 AND v_balance = 85
    );

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-HIST-OLD-' || v_suffix, v_hist_member_id, v_hist_partner_id, v_now - INTERVAL '20 days', 400)
    RETURNING PurchaseID INTO v_p_old_tier;

    CALL process_loyalty_purchase(v_p_old_tier);

    SELECT CalculatedBonus INTO v_val_1
    FROM PurchaseRuleApplication
    WHERE PurchaseID = v_p_old_tier;

    INSERT INTO test_results VALUES (
        3, 'Процедура 1', 'Краевой',
        'Применено базовое правило 5%: начислено 20.00 (а не 60.00)',
        FORMAT('Начислено %s', v_val_1),
        v_val_1 = 20
    );

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-HIST-FB-' || v_suffix, v_hist_member_id, v_issuer_id, v_now - INTERVAL '2 days', 100)
    RETURNING PurchaseID INTO v_p_fallback;

    CALL process_loyalty_purchase(v_p_fallback);

    SELECT CalculatedBonus INTO v_val_1
    FROM PurchaseRuleApplication
    WHERE PurchaseID = v_p_fallback;

    INSERT INTO test_results VALUES (
        4, 'Процедура 1', 'Краевой',
        'Применено базовое правило партнёра 10%: начислено 10.00',
        FORMAT('Начислено %s', v_val_1),
        v_val_1 = 10
    );

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-MIN-NO-' || v_suffix, v_hist_member_id, v_hist_partner_id, v_now - INTERVAL '5 days', 299.99)
    RETURNING PurchaseID INTO v_p_below_min;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-MIN-YES-' || v_suffix, v_hist_member_id, v_hist_partner_id, v_now - INTERVAL '4 days', 300.00)
    RETURNING PurchaseID INTO v_p_exact_min;

    CALL process_loyalty_purchase(v_p_below_min);
    CALL process_loyalty_purchase(v_p_exact_min);

    SELECT COUNT(*) INTO v_cnt FROM PurchaseRuleApplication WHERE PurchaseID = v_p_below_min;
    SELECT CalculatedBonus INTO v_val_1 FROM PurchaseRuleApplication WHERE PurchaseID = v_p_exact_min;

    INSERT INTO test_results VALUES (
        5, 'Процедура 1', 'Краевой',
        'Для 299.99 записей 0; для 300.00 начислено 45.00 (15%)',
        FORMAT('Для 299.99 записей: %s; для 300.00 начислено: %s', v_cnt, v_val_1),
        v_cnt = 0 AND v_val_1 = 45
    );

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-PARTIAL-' || v_suffix, v_hist_member_id, v_hist_partner_id, v_now - INTERVAL '3 days', 1000.00)
    RETURNING PurchaseID INTO v_p_partial;

    INSERT INTO BonusTransaction (MemberID, PurchaseID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_hist_member_id, v_p_partial, v_hist_partner_id, v_now - INTERVAL '3 days', 'Списание', -400.00, 'Частичная оплата чека', 0.00);

    CALL process_loyalty_purchase(v_p_partial);

    SELECT CalculatedBonus INTO v_val_1 FROM PurchaseRuleApplication WHERE PurchaseID = v_p_partial;

    INSERT INTO test_results VALUES (
        6, 'Процедура 1', 'Краевой',
        'База 600.00, начисление 15% = 90.00',
        FORMAT('Начислено %s', v_val_1),
        v_val_1 = 90
    );

    INSERT INTO Campaign (CampaignName, StartDate, EndDate, ParticipationConditions, RewardAmount)
    VALUES ('Тест-партнёры ' || v_suffix, v_now - INTERVAL '3 days', v_now + INTERVAL '3 days', '2 разных партнёра', 50)
    RETURNING CampaignID INTO v_partners_campaign_id;

    INSERT INTO CampaignPolicy (CampaignID, Measure, TargetValue, PartnerID)
    VALUES (v_partners_campaign_id, 'Партнёры', 2, NULL);

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-CP1-' || v_suffix, v_camp_member_id, v_hist_partner_id, v_now - INTERVAL '2 days', 100)
    RETURNING PurchaseID INTO v_p_cp1;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-CP2-' || v_suffix, v_camp_member_id, v_hist_partner_id, v_now - INTERVAL '1 day', 100)
    RETURNING PurchaseID INTO v_p_cp2;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-CP3-' || v_suffix, v_camp_member_id, v_acceptor_id, v_now - INTERVAL '12 hours', 100)
    RETURNING PurchaseID INTO v_p_cp3;

    CALL process_loyalty_purchase(v_p_cp1);
    CALL process_loyalty_purchase(v_p_cp2);

    SELECT CurrentValue, Status INTO v_val_1, v_status
    FROM CampaignProgress
    WHERE MemberID = v_camp_member_id AND CampaignID = v_partners_campaign_id;

    v_ok_1 := (v_val_1 = 1 AND v_status = 'В процессе');

    CALL process_loyalty_purchase(v_p_cp3);

    SELECT CurrentValue, Status INTO v_val_2, v_status
    FROM CampaignProgress
    WHERE MemberID = v_camp_member_id AND CampaignID = v_partners_campaign_id;

    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_camp_member_id;

    INSERT INTO test_results VALUES (
        7, 'Процедура 1', 'Краевой',
        'После 2 чеков одного партнёра прогресс 1; после 2-го партнёра прогресс 2 и баланс 50.00',
        FORMAT('После 2 чеков: %s; после 2-го партнёра: %s (%s), баланс %s', v_val_1, v_val_2, v_status, v_balance),
        v_ok_1 AND v_val_2 = 2 AND v_status = 'Вознаграждено' AND v_balance = 50
    );

    BEGIN
        CALL process_loyalty_purchase(v_purchase_cancelled);
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%должна быть проведена%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        8, 'Процедура 1', 'Негативный',
        'Отклонено с ошибкой статуса покупки',
        v_err,
        v_rejected
    );

    BEGIN
        CALL process_loyalty_purchase(v_purchase_future);
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%не позже текущей%';
    END;

    BEGIN
        CALL process_loyalty_purchase(-1);
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%не найдена%';
    END;

    UPDATE BonusAccount SET Status = 'Заморожен' WHERE MemberID = v_camp_member_id;
    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, PurchaseDateTime, Amount)
    VALUES ('T86-FRZ-' || v_suffix, v_camp_member_id, v_issuer_id, v_now - INTERVAL '1 hour', 200)
    RETURNING PurchaseID INTO v_purchase_frozen;

    BEGIN
        CALL process_loyalty_purchase(v_purchase_frozen);
        v_ok_3 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_3 := SQLERRM LIKE '%нет открытого бонусного счёта%';
    END;
    UPDATE BonusAccount SET Status = 'Открыт' WHERE MemberID = v_camp_member_id;

    INSERT INTO test_results VALUES (
        9, 'Процедура 1', 'Негативный',
        'Все три вызова отклонены с корректными сообщениями',
        FORMAT('Будущая дата: %s, нет ID: %s, заморожен счёт: %s', v_ok_1, v_ok_2, v_ok_3),
        v_ok_1 AND v_ok_2 AND v_ok_3
    );

    CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 70);

    SELECT TransactionID, OperationDateTime
    INTO v_debit_id, v_debit_at
    FROM BonusTransaction
    WHERE MemberID = v_member_id AND OperationType = 'Списание';

    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_member_id;
    SELECT STRING_AGG(TO_CHAR(DeductedAmount, 'FM9999999990.00'), ' + ' ORDER BY DeductionID)
    INTO v_allocations
    FROM LotDeduction
    WHERE TransactionID = v_debit_id;

    INSERT INTO test_results VALUES (
        10, 'Процедура 2', 'Позитивный / несколько записей',
        'Распределение 25.00 + 40.00 + 5.00, баланс 15.00',
        FORMAT('Распределение %s, баланс %s', v_allocations, v_balance),
        v_allocations = '25.00 + 40.00 + 5.00' AND v_balance = 15
    );

    UPDATE BonusAccount SET CurrentBalance = 10 WHERE MemberID = v_other_member_id;
    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_other_member_id, v_issuer_id, v_now - INTERVAL '1 day', 'Начисление', 10, 'Тест обнуления', 10)
    RETURNING TransactionID INTO v_tx_tmp;
    INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount, AccrualDate, ExpirationDate, AccrualBasis)
    VALUES (v_tx_tmp, v_other_member_id, 10, 10, v_now - INTERVAL '1 day', v_now + INTERVAL '30 days', 'Тест обнуления')
    RETURNING LotID INTO v_zero_lot;

    CALL redeem_loyalty_bonuses(v_other_member_id, v_acceptor_id, 10);

    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_other_member_id;
    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_zero_lot;

    INSERT INTO test_results VALUES (
        11, 'Процедура 2', 'Краевой',
        'Баланс счёта 0.00, остаток лота 0.00',
        FORMAT('Баланс %s, остаток лота %s', v_balance, v_restored),
        v_balance = 0 AND v_restored = 0
    );

    UPDATE BonusAccount SET CurrentBalance = 100 WHERE MemberID = v_other_member_id;
    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_other_member_id, v_issuer_id, v_now - INTERVAL '1 day', 'Начисление', 100, 'Тест лимита', 100)
    RETURNING TransactionID INTO v_tx_tmp;
    INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount, AccrualDate, ExpirationDate, AccrualBasis)
    VALUES (v_tx_tmp, v_other_member_id, 100, 100, v_now - INTERVAL '1 day', v_now + INTERVAL '30 days', 'Тест лимита')
    RETURNING LotID INTO v_limit_lot;

    CALL redeem_loyalty_bonuses(v_other_member_id, v_acceptor_id, 100.00);

    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_other_member_id;
    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_limit_lot;

    INSERT INTO test_results VALUES (
        12, 'Процедура 2', 'Краевой',
        'Списание выполнено, баланс 0.00, остаток лота 0.00',
        FORMAT('Баланс %s, остаток лота %s', v_balance, v_restored),
        v_balance = 0 AND v_restored = 0
    );

    UPDATE BonusAccount SET CurrentBalance = CurrentBalance + 5 WHERE MemberID = v_member_id;
    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_member_id, v_issuer_id, v_now - INTERVAL '10 days', 'Начисление', 5, 'Просроченный лот', 20)
    RETURNING TransactionID INTO v_tx_tmp;
    INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount, AccrualDate, ExpirationDate, AccrualBasis)
    VALUES (v_tx_tmp, v_member_id, 5, 5, v_now - INTERVAL '10 days', v_now - INTERVAL '8 days', 'Просроченный лот')
    RETURNING LotID INTO v_expired_lot;

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 16);
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%доступно 15.00 бонусов%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        13, 'Процедура 2', 'Краевой / негативный',
        'Отклонено с указанием доступных 15.00 бонусов',
        v_err,
        v_rejected
    );

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 20);
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%доступно 15.00 бонусов%';
        v_err := SQLERRM;
    END;

    SELECT COUNT(*) INTO v_cnt FROM BonusTransaction WHERE MemberID = v_member_id;
    SELECT CurrentBalance INTO v_balance FROM BonusAccount WHERE MemberID = v_member_id;

    INSERT INTO test_results VALUES (
        14, 'Процедура 2', 'Негативный',
        'Отклонено; баланс 20.00 (15+5), операций 5 (без новой)',
        FORMAT('%s (баланс %s, операций %s)', v_err, v_balance, v_cnt),
        v_rejected AND v_balance = 20 AND v_cnt = 5
    );

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 100.01);
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%Лимит списания%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        15, 'Процедура 2', 'Негативный / краевой',
        'Отклонено с сообщением о лимите списания',
        v_err,
        v_rejected
    );

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 0);
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%положительным числом%';
    END;

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, -5);
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%положительным числом%';
    END;

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_acceptor_id, 10.123);
        v_ok_3 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_3 := SQLERRM LIKE '%точностью до сотых%';
    END;

    BEGIN
        CALL redeem_loyalty_bonuses(v_member_id, v_issuer_id, 5);
        v_ok_4 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_4 := SQLERRM LIKE '%нет действующего правила списания%';
    END;

    UPDATE BonusAccount SET Status = 'Заморожен' WHERE MemberID = v_other_member_id;
    BEGIN
        CALL redeem_loyalty_bonuses(v_other_member_id, v_acceptor_id, 5);
        v_ok_5 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_5 := SQLERRM LIKE '%нет открытого бонусного счёта%';
    END;
    UPDATE BonusAccount SET Status = 'Открыт' WHERE MemberID = v_other_member_id;

    INSERT INTO test_results VALUES (
        16, 'Процедура 2', 'Негативный',
        'Все 5 вызовов отклонены с соответствующими ошибками',
        FORMAT('0:%s, -5:%s, 10.123:%s, нет правила:%s, заморожен:%s', v_ok_1, v_ok_2, v_ok_3, v_ok_4, v_ok_5),
        v_ok_1 AND v_ok_2 AND v_ok_3 AND v_ok_4 AND v_ok_5
    );

    SELECT DeductionID, LotID
    INTO v_short_deduction, v_lot_test
    FROM LotDeduction
    WHERE TransactionID = v_debit_id AND DeductedAmount = 5;

    SELECT AccrualDate, ExpirationDate
    INTO v_lot_accrual, v_lot_exp
    FROM BonusLot
    WHERE LotID = v_lot_test;

    UPDATE LotDeduction SET DeductedAmount = 6 WHERE DeductionID = v_short_deduction;
    SELECT RemainingAmount INTO v_balance FROM BonusLot WHERE LotID = v_lot_test;

    UPDATE LotDeduction SET DeductedAmount = 5 WHERE DeductionID = v_short_deduction;
    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_lot_test;

    INSERT INTO test_results VALUES (
        17, 'Триггер 1', 'Позитивный',
        'После увеличения 14.00, после возврата 15.00',
        FORMAT('После увеличения %s, после возврата %s', v_balance, v_restored),
        v_balance = 14 AND v_restored = 15
    );

    UPDATE BonusAccount SET CurrentBalance = CurrentBalance + 10 WHERE MemberID = v_member_id;
    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_member_id, v_issuer_id, v_now - INTERVAL '1 day', 'Начисление', 10, 'Лот для переноса', 30)
    RETURNING TransactionID INTO v_tx_tmp;
    INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount, AccrualDate, ExpirationDate, AccrualBasis)
    VALUES (v_tx_tmp, v_member_id, 10, 10, v_now - INTERVAL '1 day', v_now + INTERVAL '30 days', 'Лот для переноса')
    RETURNING LotID INTO v_lot_transfer;

    UPDATE LotDeduction SET LotID = v_lot_transfer WHERE DeductionID = v_short_deduction;
    SELECT RemainingAmount INTO v_val_1 FROM BonusLot WHERE LotID = v_lot_test;
    SELECT RemainingAmount INTO v_val_2 FROM BonusLot WHERE LotID = v_lot_transfer;
    v_ok_1 := (v_val_1 = 20 AND v_val_2 = 5);

    UPDATE LotDeduction SET LotID = v_lot_test WHERE DeductionID = v_short_deduction;
    SELECT RemainingAmount INTO v_balance FROM BonusLot WHERE LotID = v_lot_test;
    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_lot_transfer;

    INSERT INTO test_results VALUES (
        18, 'Триггер 1', 'Позитивный / краевой',
        'После переноса 20.00 и 5.00; после возврата 15.00 и 10.00',
        FORMAT('После переноса %s и %s; после возврата %s и %s', v_val_1, v_val_2, v_balance, v_restored),
        v_ok_1 AND v_balance = 15 AND v_restored = 10
    );

    INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
    VALUES
        (v_debit_id, v_lot_test, 'T86-MULTI-1', v_debit_at, 10, 'Пакетное списание 1'),
        (v_debit_id, v_lot_test, 'T86-MULTI-2', v_debit_at, 5, 'Пакетное списание 2');

    SELECT RemainingAmount INTO v_balance FROM BonusLot WHERE LotID = v_lot_test;

    DELETE FROM LotDeduction
    WHERE TransactionID = v_debit_id AND DocumentNumber IN ('T86-MULTI-1', 'T86-MULTI-2');

    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_lot_test;

    INSERT INTO test_results VALUES (
        19, 'Триггер 1', 'Краевой / множественная вставка',
        'После вставки 0.00, после удаления 15.00',
        FORMAT('После вставки %s, после удаления %s', v_balance, v_restored),
        v_balance = 0 AND v_restored = 15
    );

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES
            (v_debit_id, v_lot_test, 'T86-OVER-1', v_debit_at, 10, 'Пакет сверх остатка 1'),
            (v_debit_id, v_lot_test, 'T86-OVER-2', v_debit_at, 6, 'Пакет сверх остатка 2');
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%лот%№' || v_lot_test || '%Доступно: 5.00%';
        v_err := SQLERRM;
    END;

    SELECT RemainingAmount INTO v_restored FROM BonusLot WHERE LotID = v_lot_test;

    INSERT INTO test_results VALUES (
        20, 'Триггер 1', 'Негативный / множественная вставка',
        'Пакет отклонён (Доступно: 5.00), остаток сохранён 15.00',
        FORMAT('%s (остаток %s)', v_err, v_restored),
        v_rejected AND v_restored = 15
    );

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_lot_test, 'T86-NEG-1', v_debit_at, 16, 'Превышение остатка');
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%лот%№' || v_lot_test || '%Доступно: 15.00%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        21, 'Триггер 1', 'Негативный',
        'Ошибка с ID лота и Доступно: 15.00',
        v_err,
        v_rejected
    );

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_lot_test, 'T86-ZERO', v_debit_at, 0, 'Нулевое списание');
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%№' || v_lot_test || '%положительным%';
    END;

    BEGIN
        UPDATE LotDeduction SET DeductedAmount = -1 WHERE DeductionID = v_short_deduction;
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%№' || v_lot_test || '%положительным%';
    END;

    INSERT INTO test_results VALUES (
        22, 'Триггер 1', 'Негативный / краевой',
        'Обе попытки отклонены BEFORE-триггером с ID лота',
        FORMAT('Ноль: %s, отрицательное: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_expired_lot, 'T86-EXP-1', v_debit_at, 1, 'Просроченный лот');
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%№' || v_expired_lot || '%истёк%Доступно: 0%';
    END;

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_lot_test, 'T86-EXP-2', v_lot_exp, 1, 'Точная граница ExpirationDate');
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%№' || v_lot_test || '%истёк%Доступно: 0%';
    END;

    INSERT INTO test_results VALUES (
        23, 'Триггер 1', 'Негативный / краевой',
        'Обе попытки отклонены с ID лота и Доступно: 0',
        FORMAT('Просроченный: %s, граница срока: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_lot_test, 'T86-EARLY', v_lot_accrual - INTERVAL '1 second', 1, 'До начисления');
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%№' || v_lot_test || '%ещё не начислен%Доступно: 0%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        24, 'Триггер 1', 'Негативный / краевой',
        'Отклонено с ID лота и Доступно: 0',
        v_err,
        v_rejected
    );

    UPDATE BonusAccount SET CurrentBalance = 10 WHERE MemberID = v_other_member_id;
    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_other_member_id, v_issuer_id, v_now - INTERVAL '1 day', 'Начисление', 10, 'Чужой лот', 10)
    RETURNING TransactionID INTO v_tx_tmp;
    INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount, AccrualDate, ExpirationDate, AccrualBasis)
    VALUES (v_tx_tmp, v_other_member_id, 10, 10, v_now - INTERVAL '1 day', v_now + INTERVAL '30 days', 'Чужой лот')
    RETURNING LotID INTO v_foreign_lot;

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_debit_id, v_foreign_lot, 'T86-FOR', v_debit_at, 1, 'Чужой лот');
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%№' || v_foreign_lot || '%не относится к счёту%';
    END;

    BEGIN
        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
        VALUES (v_accrual_tx_id, v_lot_test, 'T86-ACC', v_debit_at, 1, 'Начисление вместо списания');
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%№' || v_lot_test || '%не уменьшает баланс%';
    END;

    INSERT INTO test_results VALUES (
        25, 'Триггер 1', 'Негативный',
        'Обе попытки отклонены с ID лота',
        FORMAT('Чужой лот: %s, операция начисления: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_member_id, v_issuer_id, v_now, 'Сгорание', -5, 'Плановое сгорание', 25)
    RETURNING TransactionID INTO v_expire_tx_id;

    INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
    VALUES (v_expire_tx_id, v_expired_lot, 'T86-BURN-1', v_now, 5, 'Сгорание по сроку')
    RETURNING DeductionID INTO v_expire_deduction;

    SELECT RemainingAmount INTO v_val_1 FROM BonusLot WHERE LotID = v_expired_lot;

    UPDATE LotDeduction SET Reason = 'Сгорание (уточнено)' WHERE DeductionID = v_expire_deduction;
    SELECT RemainingAmount INTO v_val_2 FROM BonusLot WHERE LotID = v_expired_lot;

    INSERT INTO test_results VALUES (
        26, 'Триггер 1', 'Краевой / позитивный',
        'Сгорание прошло (остаток 0.00), UPDATE Reason прошёл без ошибок',
        FORMAT('После сгорания %s, после UPDATE Reason %s', v_val_1, v_val_2),
        v_val_1 = 0 AND v_val_2 = 0
    );

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date, v_now::date, 10, 10)
    RETURNING SettlementID INTO v_temp_draft_id;

    UPDATE Settlement SET TotalNetAmount = 12 WHERE SettlementID = v_temp_draft_id;
    DELETE FROM Settlement WHERE SettlementID = v_temp_draft_id;
    SELECT COUNT(*) INTO v_cnt FROM Settlement WHERE SettlementID = v_temp_draft_id;

    SELECT DeductionID INTO v_long_deduction
    FROM LotDeduction
    WHERE TransactionID = v_debit_id AND DeductedAmount = 40;

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date, v_now::date, 40, 40)
    RETURNING SettlementID INTO v_approved_id;

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date, v_now::date, 5, 5)
    RETURNING SettlementID INTO v_draft_id;

    UPDATE LotDeduction SET SettlementID = v_approved_id WHERE DeductionID = v_long_deduction;
    UPDATE LotDeduction SET SettlementID = v_draft_id WHERE DeductionID = v_short_deduction;
    UPDATE Settlement SET Status = 'Утвержден' WHERE SettlementID = v_approved_id;

    SELECT Status INTO v_status FROM Settlement WHERE SettlementID = v_approved_id;

    INSERT INTO test_results VALUES (
        27, 'Триггер 2', 'Позитивный',
        'Черновик удалён (0), расчёт переведён в «Утвержден»',
        FORMAT('Удалённых осталось: %s, статус расчёта №%s: «%s»', v_cnt, v_approved_id, v_status),
        v_cnt = 0 AND v_status = 'Утвержден'
    );

    BEGIN
        UPDATE Settlement SET TotalNetAmount = 39 WHERE SettlementID = v_approved_id;
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%№' || v_approved_id || '%зафиксирован%';
    END;

    BEGIN
        DELETE FROM Settlement WHERE SettlementID = v_approved_id;
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%№' || v_approved_id || '%зафиксирован%';
    END;

    INSERT INTO test_results VALUES (
        28, 'Триггер 2', 'Негативный',
        'Обе операции отклонены с номером расчёта',
        FORMAT('UPDATE: %s, DELETE: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount, Status)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date - 20, v_now::date - 15, 0, 0, 'Закрыт')
    RETURNING SettlementID INTO v_closed_id;

    BEGIN
        UPDATE Settlement SET TotalNetAmount = 1 WHERE SettlementID = v_closed_id;
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%№' || v_closed_id || '%Закрыт%';
    END;

    BEGIN
        DELETE FROM Settlement WHERE SettlementID = v_closed_id;
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%№' || v_closed_id || '%Закрыт%';
    END;

    INSERT INTO test_results VALUES (
        29, 'Триггер 2', 'Негативный / краевой',
        'Обе операции отклонены с номером закрытого расчёта',
        FORMAT('UPDATE: %s, DELETE: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    BEGIN
        UPDATE LotDeduction SET SettlementID = NULL WHERE DeductionID = v_long_deduction;
        v_ok_1 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_1 := SQLERRM LIKE '%состав операций расчёта №' || v_approved_id;
    END;

    BEGIN
        UPDATE BonusTransaction SET SettlementID = v_approved_id WHERE TransactionID = v_accrual_tx_id;
        v_ok_2 := FALSE;
    EXCEPTION WHEN raise_exception THEN
        v_ok_2 := SQLERRM LIKE '%состав операций расчёта №' || v_approved_id;
    END;

    INSERT INTO test_results VALUES (
        30, 'Триггер 2', 'Негативный',
        'Обе попытки отклонены с номером утверждённого расчёта',
        FORMAT('Исключение: %s, добавление: %s', v_ok_1, v_ok_2),
        v_ok_1 AND v_ok_2
    );

    BEGIN
        UPDATE Settlement SET Status = 'Утвержден' WHERE SettlementID = v_draft_id;
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%уже включена в расчёт №' || v_approved_id || '%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        31, 'Триггер 2', 'Негативный',
        'Отклонено с номером конфликтующего расчёта',
        v_err,
        v_rejected
    );

    UPDATE Settlement
    SET PeriodStart = v_now::date - 5, PeriodEnd = v_now::date
    WHERE SettlementID = v_draft_id;

    BEGIN
        UPDATE Settlement SET Status = 'Утвержден' WHERE SettlementID = v_draft_id;
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%уже включена в расчёт №' || v_approved_id || '%';
        v_err := SQLERRM;
    END;

    INSERT INTO test_results VALUES (
        32, 'Триггер 2', 'Краевой / негативный',
        'Отклонено с номером конфликтующего расчёта',
        v_err,
        v_rejected
    );

    UPDATE Settlement
    SET PeriodStart = v_now::date + 1, PeriodEnd = v_now::date + 5, Status = 'Утвержден'
    WHERE SettlementID = v_draft_id;

    SELECT Status INTO v_status FROM Settlement WHERE SettlementID = v_draft_id;

    INSERT INTO test_results VALUES (
        33, 'Триггер 2', 'Краевой / позитивный',
        'Второй расчёт успешно утверждён',
        FORMAT('Расчёт №%s в статусе «%s»', v_draft_id, v_status),
        v_status = 'Утвержден'
    );

    INSERT INTO BonusTransaction (MemberID, PartnerID, OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
    VALUES (v_other_member_id, v_acceptor_id, v_now, 'Списание', -4, 'Тест пакетного расчёта', 6)
    RETURNING TransactionID INTO v_batch_tx;

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date, v_now::date, 2, 2)
    RETURNING SettlementID INTO v_batch_draft_1;

    INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalDeductedAmount, TotalNetAmount)
    VALUES (v_issuer_id, v_acceptor_id, v_now::date, v_now::date, 2, 2)
    RETURNING SettlementID INTO v_batch_draft_2;

    INSERT INTO LotDeduction (TransactionID, LotID, SettlementID, DocumentNumber, DeductionDateTime, DeductedAmount, Reason)
    VALUES
        (v_batch_tx, v_foreign_lot, v_batch_draft_1, 'T86-S1', v_now, 2, 'Пакет расчётов 1'),
        (v_batch_tx, v_foreign_lot, v_batch_draft_2, 'T86-S2', v_now, 2, 'Пакет расчётов 2');

    BEGIN
        UPDATE Settlement
        SET Status = 'Утвержден'
        WHERE SettlementID IN (v_batch_draft_1, v_batch_draft_2);
        v_rejected := FALSE;
        v_err := 'Ошибка не возникла';
    EXCEPTION WHEN raise_exception THEN
        v_rejected := SQLERRM LIKE '%уже включена в расчёт №%';
        v_err := SQLERRM;
    END;

    SELECT COUNT(*) INTO v_cnt
    FROM Settlement
    WHERE SettlementID IN (v_batch_draft_1, v_batch_draft_2) AND Status = 'Черновик';

    INSERT INTO test_results VALUES (
        34, 'Триггер 2', 'Негативный / несколько записей',
        'Пакет отклонён, оба расчёта остались в статусе «Черновик»',
        FORMAT('%s (черновиков: %s)', v_err, v_cnt),
        v_rejected AND v_cnt = 2
    );

    SELECT COUNT(*) INTO v_cnt FROM test_results WHERE passed;
    RAISE NOTICE 'Пройдено тестов: % из 34', v_cnt;
END;
$$;

SELECT test_no AS "№",
       object_name AS "Объект",
       test_type AS "Тип теста",
       expected AS "Ожидается",
       actual AS "Фактически",
       CASE WHEN passed THEN 'OK' ELSE 'ОШИБКА' END AS "Статус"
FROM test_results
ORDER BY test_no;

ROLLBACK;