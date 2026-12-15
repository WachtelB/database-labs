DO $seed$
DECLARE
    snapshot_date date := CURRENT_DATE;
    current_month date := DATE_TRUNC('month', CURRENT_DATE)::date;
    first_month date := (current_month - INTERVAL '7 months')::date;
    entry record;
    applied_rule record;
    lot record;
    application_id bigint;
    operation_id bigint;
    available numeric;
    spend numeric;
    to_allocate numeric;
    from_lot numeric;
    earned numeric;
BEGIN
    PERFORM pg_advisory_xact_lock(8602026);
    IF EXISTS (SELECT FROM Partner WHERE RegNumber = '1267700860001') THEN
        RAISE NOTICE 'Учебный набор «Пожалуйсто» уже загружен';
        RETURN;
    END IF;

    CREATE TEMP TABLE seed86_partners (
        number integer PRIMARY KEY,
        name text, reg_number text, category text, accrual_pct numeric, base_check integer
    ) ON COMMIT DROP;

    INSERT INTO seed86_partners VALUES
        (1, 'Булочная «Тёплый хлеб»',    '1267700860001', 'Выпечка и напитки', 5, 280),
        (2, 'Книжный «Переплёт»',       '1267700860002', 'Книги и канцтовары', 7, 650),
        (3, 'Супермаркет «Листок»',     '1267700860003', 'Продукты', 3, 900),
        (4, 'Спортмагазин «Маршрут»',   '1267700860004', 'Спорттовары', 6, 2500),
        (5, 'Магазин «Дом и свет»',     '1267700860005', 'Товары для дома', 5, 1500),
        (6, 'Театр «Малая сцена»',      '1267700860006', 'Билеты', 4, 1100),
        (7, 'Цветочная «Вереск»',       '1267700860007', 'Цветы и подарки', 5, 800);

    INSERT INTO Partner (PartnerName, RegNumber, LegalDetails, ContactInfo, CooperationTerms)
    SELECT name, reg_number, 'Учебная организация, рег. номер ' || reg_number,
           'partner' || number || '@p86.example.test', '1 бонус = 1 рубль. Клиринг раз в месяц.'
    FROM seed86_partners
    ORDER BY number;

    INSERT INTO PartnerContract (ContractNumber, PartnerID, SignDate, StartDate, MainTerms)
    SELECT 'PL86-' || s.number, p.PartnerID, first_month - 5, first_month,
           'Начисление по уровню участника. Оплата бонусами до 30% чека.'
    FROM seed86_partners s
    JOIN Partner p ON p.RegNumber = s.reg_number;

    INSERT INTO Tier (TierName, ThresholdValue, AccrualRate, Privileges) VALUES
        ('Базовый', 0, 1, 'Стандартное начисление'),
        ('Серебряный', 10000, 1.25, 'Повышенное начисление'),
        ('Золотой', 50000, 1.50, 'Максимальное начисление')
    ON CONFLICT (TierName) DO NOTHING;

    INSERT INTO LoyaltyRule (RuleCode, TierID, ContractID, RuleName, OperationType,
                             PurchaseCategories, ApplicationConditions, PercentageValue,
                             LimitRestriction, StartDate, EndDate)
    SELECT 'PL86-' || s.number || '-' || t.TierID || '-' || rule.code,
           t.TierID, c.ContractID, rule.name, rule.operation_type, s.category,
           rule.conditions, rule.rate, rule.amount_limit, c.StartDate, c.StartDate + INTERVAL '5 years'
    FROM seed86_partners s
    JOIN PartnerContract c ON c.ContractNumber = 'PL86-' || s.number
    CROSS JOIN Tier t
    CROSS JOIN LATERAL (VALUES
        ('earn', 'Начисление на оплаченную деньгами сумму', 'Начисление',
         'Начисление на денежную часть покупки', LEAST(s.accrual_pct * t.AccrualRate, 100), 2000),
        ('spend', 'Оплата бонусами', 'Списание',
         'Оплата до 30% чека в пределах доступного остатка', 30, 1500)
    ) rule(code, name, operation_type, conditions, rate, amount_limit)
    WHERE t.TierName IN ('Базовый', 'Серебряный', 'Золотой');

    CREATE TEMP TABLE seed86_profiles (
        number integer PRIMARY KEY,
        full_name text, joining_month integer, monthly_visits integer,
        favorite_shop integer, check_factor numeric
    ) ON COMMIT DROP;

    INSERT INTO seed86_profiles VALUES
        (1,  'Мария Кузнецова',  0, 4, 3, 1.60),
        (2,  'Дмитрий Орлов',    0, 3, 4, 2.40),
        (3,  'Елена Смирнова',   0, 2, 2, 1.20),
        (4,  'Артём Волков',    0, 3, 1, 0.90),
        (5,  'Анна Морозова',   0, 2, 5, 2.00),
        (6,  'Кирилл Новиков',  1, 2, 6, 1.30),
        (7,  'Ольга Соколова',  1, 3, 3, 1.10),
        (8,  'Игорь Попов',     2, 1, 4, 1.40),
        (9,  'Софья Лебедева',  2, 2, 2, 1.00),
        (10, 'Павел Козлов',    3, 2, 5, 1.20),
        (11, 'Ирина Белова',    3, 1, 6, 1.10),
        (12, 'Максим Фёдоров',  4, 1, 7, 0.95),
        (13, 'Вера Васильева',   5, 1, 1, 0.85),
        (14, 'Алексей Егоров',  6, 0, 3, 1.00);

    INSERT INTO Member (FullName, Email, Phone, RegistrationDate)
    SELECT full_name, 'member' || number || '@p86.example.test',
           '+7900860' || LPAD(number::text, 4, '0'),
           (first_month + MAKE_INTERVAL(months => joining_month))::date
    FROM seed86_profiles
    ORDER BY number;

    INSERT INTO BonusAccount (MemberID, OpenedDate)
    SELECT MemberID, RegistrationDate
    FROM Member
    WHERE Email LIKE 'member%@p86.example.test';

    INSERT INTO Card (CardNumber, MemberID, IssueDate, ExpirationDate)
    SELECT 'PL86-C-' || f.number, m.MemberID, m.RegistrationDate,
           (m.RegistrationDate + INTERVAL '3 years')::date
    FROM seed86_profiles f
    JOIN Member m ON m.Email = 'member' || f.number || '@p86.example.test';

    CREATE TEMP TABLE seed86_receipts ON COMMIT DROP AS
    WITH visits AS (
        SELECT f.number AS member_number, f.check_factor, f.favorite_shop,
               month.n AS month_number, visit.n AS visit_number,
               (first_month + MAKE_INTERVAL(months => month.n))::date
                   + 1 + MOD(f.number * 3 + month.n * 7 + visit.n * 11, 26) AS visit_date,
               f.number * 101 + month.n * 43 + visit.n * 67 AS variation
        FROM seed86_profiles f
        CROSS JOIN LATERAL GENERATE_SERIES(f.joining_month, 7) month(n)
        CROSS JOIN LATERAL GENERATE_SERIES(
            1, f.monthly_visits - CASE WHEN MOD(f.number + month.n, 7) = 0 THEN 1 ELSE 0 END
        ) visit(n)
    )
    SELECT 'PL86-CH-' || v.member_number || '-' || v.month_number || '-' || v.visit_number AS receipt,
           v.member_number, s.reg_number, v.visit_date + TIME '09:00'
               + MAKE_INTERVAL(mins => MOD(v.variation * 13, 660)) AS purchased_at,
           ROUND((s.base_check + MOD(v.variation * 17, s.base_check * 2)) * v.check_factor
                 * CASE WHEN MOD(v.variation, 9) = 0 THEN 2.5 ELSE 1 END / 10) * 10 AS amount,
           MOD(v.variation, 19) = 0 AS cancelled,
           MOD(v.variation, 11) <> 0 AS used_card,
           MOD(v.variation, 4) = 0 AS wants_to_spend
    FROM visits v
    JOIN seed86_partners s ON s.number = CASE
        WHEN v.visit_number = 1 THEN v.favorite_shop
        ELSE 1 + MOD(v.member_number + 2 * v.visit_number + v.month_number, 7)
    END
    WHERE v.visit_date < snapshot_date;

    INSERT INTO Purchase (ExternalID, MemberID, PartnerID, CardID, PurchaseDateTime, Amount, Status)
    SELECT r.receipt, m.MemberID, p.PartnerID, c.CardID, r.purchased_at, r.amount,
           CASE WHEN r.cancelled THEN 'Отменена' ELSE 'Проведена' END
    FROM seed86_receipts r
    JOIN Member m ON m.Email = 'member' || r.member_number || '@p86.example.test'
    JOIN Partner p ON p.RegNumber = r.reg_number
    LEFT JOIN Card c ON c.CardNumber = 'PL86-C-' || r.member_number AND r.used_card
    ORDER BY r.purchased_at, r.receipt;

    -- Уровень пересматривается в начале каждого месяца по покупкам за три месяца.
    WITH reviews AS (
        SELECT m.MemberID, review.at,
               (SELECT COALESCE(SUM(p.Amount), 0)
                FROM Purchase p
                WHERE p.MemberID = m.MemberID AND p.Status = 'Проведена'
                  AND p.PurchaseDateTime >= review.at - INTERVAL '3 months'
                  AND p.PurchaseDateTime < review.at) AS recent_sales
        FROM Member m
        CROSS JOIN LATERAL GENERATE_SERIES(
            m.RegistrationDate::timestamp, current_month::timestamp, INTERVAL '1 month'
        ) review(at)
        WHERE m.Email LIKE 'member%@p86.example.test'
    ),
    choices AS (
        SELECT r.MemberID, r.at, t.TierID, t.TierName,
               LAG(t.TierName) OVER (PARTITION BY r.MemberID ORDER BY r.at) AS previous
        FROM reviews r
        CROSS JOIN LATERAL (
            SELECT TierID, TierName
            FROM Tier
            WHERE TierName IN ('Базовый', 'Серебряный', 'Золотой')
              AND ThresholdValue <= r.recent_sales
            ORDER BY ThresholdValue DESC, TierID
            LIMIT 1
        ) t
    )
    INSERT INTO MemberTierHistory (MemberID, StartDate, TierID, EndDate, PreviousTierValue)
    SELECT MemberID, at, TierID, LEAD(at) OVER (PARTITION BY MemberID ORDER BY at), previous
    FROM choices
    WHERE TierName IS DISTINCT FROM previous;

    UPDATE Member m
    SET CurrentTierName = t.TierName
    FROM MemberTierHistory h
    JOIN Tier t USING (TierID)
    WHERE h.MemberID = m.MemberID AND h.EndDate IS NULL AND m.Email LIKE 'member%@p86.example.test';

    -- Кампании ведут собственный журнал подходящих покупок.
    CREATE TEMP TABLE seed86_campaigns ON COMMIT DROP AS
    SELECT v.*, first_month + MAKE_INTERVAL(months => v.month_offset) AS starts_at,
           first_month + MAKE_INTERVAL(months => v.month_offset + v.month_count)
               - INTERVAL '1 second' AS ends_at
    FROM (VALUES
        (1, 'Покупки рядом', 'Четыре покупки у партнёров программы', 120, 4, 0, 2, NULL::integer),
        (2, 'Уютный дом', 'Покупки в «Дом и свет» на сумму от 5 000 рублей', 350, 5000, 3, 3, 5),
        (3, 'Билеты на вечер', 'Две покупки билетов в «Малой сцене»', 200, 2, 6, 2, 6),
        (4, 'Цветы к празднику', 'Две покупки в «Вереске»', 160, 2, 8, 1, 7)
    ) v(number, name, conditions, reward, target, month_offset, month_count, shop_number);

    INSERT INTO Campaign (CampaignName, StartDate, EndDate, ParticipationConditions, RewardAmount, Status)
    SELECT name, starts_at, ends_at, conditions, reward,
           CASE WHEN starts_at >= snapshot_date THEN 'Планируется'
                WHEN ends_at < snapshot_date THEN 'Завершена' ELSE 'Активна' END
    FROM seed86_campaigns;

    INSERT INTO CampaignProgress (MemberID, CampaignID, TargetValue, UpdatedAt)
    SELECT m.MemberID, c.CampaignID, s.target, GREATEST(s.starts_at, m.RegistrationDate)
    FROM seed86_campaigns s
    JOIN Campaign c ON c.CampaignName = s.name
    CROSS JOIN seed86_profiles f
    JOIN Member m ON m.Email = 'member' || f.number || '@p86.example.test'
    WHERE s.starts_at < snapshot_date AND m.RegistrationDate::timestamp <= s.ends_at
      AND MOD(f.number + s.number, 4) <> 0;

    INSERT INTO CampaignProgressEvent (PurchaseID, ProgressID, ExternalEventCode, EventDateTime,
                                       ContributionAmount)
    SELECT p.PurchaseID, cp.ProgressID, p.ExternalID || '-PROMO-' || s.number,
           p.PurchaseDateTime + INTERVAL '1 minute',
           CASE WHEN s.number = 2 THEN p.Amount ELSE 1 END
    FROM seed86_campaigns s
    JOIN Campaign c ON c.CampaignName = s.name
    JOIN CampaignProgress cp ON cp.CampaignID = c.CampaignID
    JOIN Purchase p ON p.MemberID = cp.MemberID
                   AND p.PurchaseDateTime >= c.StartDate
                   AND p.PurchaseDateTime + INTERVAL '1 minute' <= c.EndDate
                   AND p.Status = 'Проведена'
    JOIN Partner partner ON partner.PartnerID = p.PartnerID
    JOIN seed86_partners sp ON sp.reg_number = partner.RegNumber
    WHERE s.shop_number IS NULL OR s.shop_number = sp.number;

    UPDATE CampaignProgress cp
    SET CurrentValue = progress.total,
        UpdatedAt = progress.latest,
        Status = CASE WHEN progress.total >= cp.TargetValue AND c.EndDate < snapshot_date::timestamp
                      THEN 'Вознаграждено'
                      WHEN progress.total >= cp.TargetValue THEN 'Выполнено'
                      ELSE 'В процессе' END
    FROM (
        SELECT ProgressID, SUM(ContributionAmount) AS total, MAX(EventDateTime) AS latest
        FROM CampaignProgressEvent
        WHERE ExternalEventCode LIKE 'PL86-CH-%'
        GROUP BY ProgressID
    ) progress, Campaign c
    WHERE cp.ProgressID = progress.ProgressID AND c.CampaignID = cp.CampaignID;

    FOR entry IN
        SELECT p.PurchaseID, p.MemberID, p.PartnerID, NULL::bigint AS progress_id, c.ContractID,
               h.TierID, p.PurchaseDateTime AS at, p.Amount, r.wants_to_spend, r.cancelled
        FROM seed86_receipts r
        JOIN Member m ON m.Email = 'member' || r.member_number || '@p86.example.test'
        JOIN Purchase p ON p.MemberID = m.MemberID AND p.ExternalID = r.receipt
        JOIN seed86_partners s ON s.reg_number = r.reg_number
        JOIN PartnerContract c ON c.ContractNumber = 'PL86-' || s.number
        JOIN MemberTierHistory h ON h.MemberID = p.MemberID AND h.StartDate <= p.PurchaseDateTime
                                AND (h.EndDate > p.PurchaseDateTime OR h.EndDate IS NULL)
        UNION ALL
        SELECT NULL, cp.MemberID, NULL, cp.ProgressID, NULL, NULL,
               c.EndDate + INTERVAL '1 second', c.RewardAmount, false, false
        FROM seed86_campaigns s
        JOIN Campaign c ON c.CampaignName = s.name
        JOIN CampaignProgress cp ON cp.CampaignID = c.CampaignID
        WHERE cp.Status = 'Вознаграждено'
        ORDER BY at, PurchaseID, progress_id
    LOOP
        spend := 0;
        IF entry.wants_to_spend AND NOT entry.cancelled THEN
            SELECT RuleID, PercentageValue, LimitRestriction INTO STRICT applied_rule
            FROM LoyaltyRule
            WHERE ContractID = entry.ContractID AND TierID = entry.TierID
              AND OperationType = 'Списание';

            SELECT COALESCE(SUM(RemainingAmount), 0) INTO available
            FROM BonusLot
            WHERE MemberID = entry.MemberID AND ExpirationDate > entry.at;

            spend := LEAST(available, ROUND(entry.Amount * applied_rule.PercentageValue / 100, 2),
                           applied_rule.LimitRestriction);
            IF spend > 0 THEN
                INSERT INTO PurchaseRuleApplication (PurchaseID, RuleID, CalculatedBonus, AppliedAt)
                VALUES (entry.PurchaseID, applied_rule.RuleID, spend, entry.at)
                RETURNING RuleApplicationID INTO application_id;

                INSERT INTO BonusTransaction (MemberID, PurchaseID, PartnerID, RuleApplicationID,
                                              OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
                VALUES (entry.MemberID, entry.PurchaseID, entry.PartnerID, application_id,
                        entry.at, 'Списание', -spend, 'Оплата части покупки бонусами', 0)
                RETURNING TransactionID INTO operation_id;

                to_allocate := spend;
                FOR lot IN
                    SELECT LotID, RemainingAmount FROM BonusLot
                    WHERE MemberID = entry.MemberID AND RemainingAmount > 0 AND ExpirationDate > entry.at
                    ORDER BY AccrualDate, LotID
                LOOP
                    EXIT WHEN to_allocate = 0;
                    from_lot := LEAST(to_allocate, lot.RemainingAmount);
                    INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime,
                                              DeductedAmount, Reason)
                    VALUES (operation_id, lot.LotID, 'PL86-SP-' || entry.PurchaseID,
                            entry.at, from_lot, 'Оплата покупки');
                    UPDATE BonusLot SET RemainingAmount = RemainingAmount - from_lot WHERE LotID = lot.LotID;
                    to_allocate := to_allocate - from_lot;
                END LOOP;
            END IF;
        END IF;

        application_id := NULL;
        earned := entry.Amount;
        IF entry.PurchaseID IS NOT NULL THEN
            SELECT RuleID, PercentageValue, LimitRestriction INTO STRICT applied_rule
            FROM LoyaltyRule
            WHERE ContractID = entry.ContractID AND TierID = entry.TierID
              AND OperationType = 'Начисление';

            earned := LEAST(ROUND((entry.Amount - spend) * applied_rule.PercentageValue / 100, 2),
                            applied_rule.LimitRestriction);
            INSERT INTO PurchaseRuleApplication (PurchaseID, RuleID, CalculatedBonus, AppliedAt)
            VALUES (entry.PurchaseID, applied_rule.RuleID, earned, entry.at)
            RETURNING RuleApplicationID INTO application_id;
        END IF;

        INSERT INTO BonusTransaction (MemberID, PurchaseID, PartnerID, ProgressID, RuleApplicationID,
                                      OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
        VALUES (entry.MemberID, entry.PurchaseID, entry.PartnerID, entry.progress_id, application_id,
                entry.at + INTERVAL '1 second', 'Начисление', earned,
                CASE WHEN entry.progress_id IS NULL THEN 'Начисление по чеку'
                     ELSE 'Награда за кампанию' END, 0)
        RETURNING TransactionID INTO operation_id;

        INSERT INTO BonusLot (TransactionID, MemberID, InitialAmount, RemainingAmount,
                              AccrualDate, ExpirationDate, AccrualBasis)
        VALUES (operation_id, entry.MemberID, earned, CASE WHEN entry.cancelled THEN 0 ELSE earned END,
                entry.at + INTERVAL '1 second',
                entry.at + CASE WHEN entry.progress_id IS NULL THEN INTERVAL '120 days 1 second'
                                ELSE INTERVAL '90 days 1 second' END,
                CASE WHEN entry.progress_id IS NULL THEN 'Покупка у партнёра' ELSE 'Награда за кампанию' END)
        RETURNING LotID INTO lot;

        IF entry.cancelled THEN
            INSERT INTO BonusTransaction (MemberID, PurchaseID, PartnerID, RuleApplicationID,
                                          OperationDateTime, OperationType, BonusAmount, Reason, BalanceAfter)
            VALUES (entry.MemberID, entry.PurchaseID, entry.PartnerID, application_id,
                    entry.at + INTERVAL '1 minute', 'Сторно', -earned, 'Отмена покупки', 0)
            RETURNING TransactionID INTO operation_id;

            INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime,
                                      DeductedAmount, Reason)
            VALUES (operation_id, lot.LotID, 'PL86-REV-' || entry.PurchaseID,
                    entry.at + INTERVAL '1 minute', earned, 'Отмена начисления по чеку');
        END IF;
    END LOOP;

    FOR lot IN
        SELECT l.LotID, l.MemberID, l.ExpirationDate, l.RemainingAmount
        FROM BonusLot l
        JOIN Member m USING (MemberID)
        WHERE m.Email LIKE 'member%@p86.example.test'
          AND l.RemainingAmount > 0 AND l.ExpirationDate < snapshot_date
    LOOP
        INSERT INTO BonusTransaction (MemberID, OperationDateTime, OperationType, BonusAmount,
                                      Reason, BalanceAfter)
        VALUES (lot.MemberID, lot.ExpirationDate, 'Сгорание', -lot.RemainingAmount,
                'Истёк срок бонусного лота', 0)
        RETURNING TransactionID INTO operation_id;

        INSERT INTO LotDeduction (TransactionID, LotID, DocumentNumber, DeductionDateTime,
                                  DeductedAmount, Reason)
        VALUES (operation_id, lot.LotID, 'PL86-EXP-' || lot.LotID, lot.ExpirationDate,
                lot.RemainingAmount, 'Истечение срока действия бонусов');

        UPDATE BonusLot SET RemainingAmount = 0 WHERE LotID = lot.LotID;
    END LOOP;

    WITH balances AS (
        SELECT bt.TransactionID, SUM(bt.BonusAmount) OVER (
            PARTITION BY bt.MemberID ORDER BY bt.OperationDateTime, bt.TransactionID
            ROWS UNBOUNDED PRECEDING
        ) AS balance
        FROM BonusTransaction bt
        JOIN Member m USING (MemberID)
        WHERE m.Email LIKE 'member%@p86.example.test'
    )
    UPDATE BonusTransaction bt
    SET BalanceAfter = b.balance
    FROM balances b
    WHERE b.TransactionID = bt.TransactionID;

    WITH balances AS (
        SELECT bt.MemberID, SUM(bt.BonusAmount) AS balance
        FROM BonusTransaction bt
        JOIN Member m USING (MemberID)
        WHERE m.Email LIKE 'member%@p86.example.test'
        GROUP BY bt.MemberID
    )
    UPDATE BonusAccount a SET CurrentBalance = b.balance
    FROM balances b
    WHERE b.MemberID = a.MemberID;

    -- Межпартнёрский клиринг строится из фактической оплаты чужими бонусами.
    CREATE TEMP TABLE seed86_clearing ON COMMIT DROP AS
    SELECT d.DeductionID, d.LotID, issuer.PartnerID AS issuer_id, spend_at.PartnerID AS acceptor_id,
           sh.number AS issuer_number, DATE_TRUNC('month', d.DeductionDateTime)::date AS month_start,
           l.InitialAmount, d.DeductedAmount
    FROM LotDeduction d
    JOIN BonusLot l USING (LotID)
    JOIN BonusTransaction issuer ON issuer.TransactionID = l.TransactionID
    JOIN BonusTransaction spend_at ON spend_at.TransactionID = d.TransactionID
    JOIN Partner p ON p.PartnerID = issuer.PartnerID
    JOIN seed86_partners sh ON sh.reg_number = p.RegNumber
    WHERE spend_at.OperationType = 'Списание' AND spend_at.PartnerID <> issuer.PartnerID
      AND d.DeductionDateTime < current_month;

    CREATE TEMP TABLE seed86_statements ON COMMIT DROP AS
    WITH lots AS (
        SELECT issuer_id, acceptor_id, issuer_number, month_start, LotID,
               MAX(InitialAmount) AS issued, SUM(DeductedAmount) AS redeemed
        FROM seed86_clearing
        GROUP BY issuer_id, acceptor_id, issuer_number, month_start, LotID
    ),
    amounts AS (
        SELECT issuer_id, acceptor_id, issuer_number, month_start,
               (month_start + INTERVAL '1 month')::date - 1 AS month_end,
               SUM(issued) AS issued, SUM(redeemed) AS redeemed
        FROM lots
        GROUP BY issuer_id, acceptor_id, issuer_number, month_start
    ),
    posted AS (
        INSERT INTO Settlement (PartnerAID, PartnerBID, PeriodStart, PeriodEnd,
                                TotalAccruedAmount, TotalDeductedAmount, TotalNetAmount, Status)
        SELECT issuer_id, acceptor_id, month_start, month_end, issued, redeemed, redeemed,
               CASE WHEN month_end + 4 >= snapshot_date THEN 'Черновик' ELSE 'Утвержден' END
        FROM amounts
        RETURNING SettlementID, PartnerAID, PartnerBID, PeriodStart, PeriodEnd, TotalNetAmount, Status
    )
    SELECT p.*, a.issuer_number
    FROM posted p
    JOIN amounts a ON (a.issuer_id, a.acceptor_id, a.month_start) =
                      (p.PartnerAID, p.PartnerBID, p.PeriodStart);

    UPDATE LotDeduction d SET SettlementID = s.SettlementID
    FROM seed86_clearing c
    JOIN seed86_statements s ON (s.PartnerAID, s.PartnerBID, s.PeriodStart) =
                               (c.issuer_id, c.acceptor_id, c.month_start)
    WHERE d.DeductionID = c.DeductionID;

    INSERT INTO SettlementPayment (PayerPartnerID, ReceiverPartnerID, SettlementID, PaymentDateTime,
                                   Amount, Purpose)
    SELECT s.PartnerAID, s.PartnerBID, s.SettlementID, payment.due_on + TIME '12:00',
           payment.amount, 'Компенсация бонусов за ' || TO_CHAR(s.PeriodStart, 'YYYY-MM')
    FROM seed86_statements s
    CROSS JOIN LATERAL (
        SELECT CASE WHEN MOD(s.issuer_number, 3) = 0 THEN ROUND(s.TotalNetAmount * 0.70, 2)
                    ELSE s.TotalNetAmount END AS first_payment
    ) split
    CROSS JOIN LATERAL (VALUES
        (s.PeriodEnd + 8, split.first_payment),
        (s.PeriodEnd + 45, s.TotalNetAmount - split.first_payment)
    ) payment(due_on, amount)
    WHERE s.Status = 'Утвержден' AND payment.due_on < snapshot_date AND payment.amount > 0;

    WITH paid AS (
        SELECT p.SettlementID, SUM(p.Amount) AS amount
        FROM SettlementPayment p
        JOIN seed86_statements s USING (SettlementID)
        GROUP BY p.SettlementID
    )
    UPDATE Settlement s SET Status = 'Закрыт'
    FROM paid p
    WHERE s.SettlementID = p.SettlementID AND p.amount = s.TotalNetAmount;
END;
$seed$;
