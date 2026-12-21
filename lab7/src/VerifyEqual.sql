-- Проверка эквивалентности Запроса 4
WITH orig AS (
    WITH valid_events AS (
        SELECT e.ProgressID, e.PurchaseID, p.PartnerID, e.EventID, e.EventDateTime,
               SUM(e.ContributionAmount) OVER (
                   PARTITION BY e.ProgressID ORDER BY e.EventDateTime, e.EventID
                   ROWS UNBOUNDED PRECEDING
               ) AS accumulated
        FROM CampaignProgressEvent e
        JOIN CampaignProgress cp USING (ProgressID)
        JOIN Campaign c USING (CampaignID)
        JOIN Purchase p ON p.PurchaseID = e.PurchaseID
                       AND p.MemberID = cp.MemberID AND p.Status = 'Проведена'
        WHERE e.EventDateTime BETWEEN c.StartDate AND c.EndDate
          AND p.PurchaseDateTime BETWEEN c.StartDate AND c.EndDate
          AND e.EventDateTime >= p.PurchaseDateTime
          AND e.EventDateTime <= LOCALTIMESTAMP
    ),
    rewards AS (
        SELECT ProgressID, MIN(OperationDateTime) AS first_reward_at, SUM(BonusAmount) AS awarded
        FROM BonusTransaction
        WHERE ProgressID IS NOT NULL AND OperationType = 'Начисление'
          AND BonusAmount > 0 AND OperationDateTime <= LOCALTIMESTAMP
        GROUP BY ProgressID
    ),
    participant_metrics AS (
        SELECT cp.CampaignID, cp.ProgressID, r.awarded, r.first_reward_at,
               MIN(e.EventDateTime) FILTER (WHERE e.accumulated >= cp.TargetValue) AS completed_at,
               COUNT(e.PurchaseID) FILTER (WHERE e.EventDateTime <= r.first_reward_at)
                   AS purchases_before_reward,
               COUNT(DISTINCT e.PartnerID) AS partner_count
        FROM CampaignProgress cp
        LEFT JOIN valid_events e USING (ProgressID)
        LEFT JOIN rewards r USING (ProgressID)
        GROUP BY cp.CampaignID, cp.ProgressID, r.awarded, r.first_reward_at
    ),
    campaign_metrics AS (
        SELECT c.CampaignID, c.CampaignName,
               COUNT(p.ProgressID) AS participant_count,
               COUNT(p.completed_at) AS completed_count,
               COALESCE(SUM(p.awarded), 0) AS awarded_bonuses,
               AVG(p.completed_at - c.StartDate) AS avg_time_to_goal,
               AVG(p.purchases_before_reward) FILTER (WHERE p.first_reward_at IS NOT NULL)
                   AS avg_purchases_before_reward,
               COUNT(*) FILTER (WHERE p.partner_count > 1) AS multi_partner_participants
        FROM Campaign c
        LEFT JOIN participant_metrics p USING (CampaignID)
        GROUP BY c.CampaignID
    ),
    percentages AS (
        SELECT *,
               COALESCE(100.0 * completed_count / NULLIF(participant_count, 0), 0) AS completion_pct,
               COALESCE(100.0 * multi_partner_participants / NULLIF(participant_count, 0), 0)
                   AS multi_partner_pct
        FROM campaign_metrics
    )
    SELECT CampaignID, CampaignName, participant_count, completed_count, awarded_bonuses,
           avg_time_to_goal, ROUND(completion_pct, 2) AS completion_pct,
           ROUND(avg_purchases_before_reward, 2) AS avg_purchases_before_reward,
           ROUND(multi_partner_pct, 2) AS multi_partner_pct,
           DENSE_RANK() OVER (ORDER BY completion_pct DESC, awarded_bonuses DESC) AS campaign_rank
    FROM percentages
),
opt AS (
    WITH rewards AS MATERIALIZED (
        SELECT ProgressID, MIN(OperationDateTime) AS first_reward_at, SUM(BonusAmount) AS awarded
        FROM BonusTransaction
        WHERE ProgressID IS NOT NULL AND OperationType = 'Начисление'
          AND BonusAmount > 0 AND OperationDateTime <= LOCALTIMESTAMP
        GROUP BY ProgressID
    ),
    valid_events AS (
        SELECT e.ProgressID, e.PurchaseID, p.PartnerID, e.EventDateTime, cp.TargetValue, r.first_reward_at,
               SUM(e.ContributionAmount) OVER (
                   PARTITION BY e.ProgressID ORDER BY e.EventDateTime, e.EventID
                   ROWS UNBOUNDED PRECEDING
               ) AS accumulated
        FROM CampaignProgressEvent e
        JOIN CampaignProgress cp ON cp.ProgressID = e.ProgressID
        JOIN Campaign c ON c.CampaignID = cp.CampaignID
        JOIN Purchase p ON p.PurchaseID = e.PurchaseID
                       AND p.MemberID = cp.MemberID AND p.Status = 'Проведена'
        LEFT JOIN rewards r ON r.ProgressID = e.ProgressID
        WHERE e.EventDateTime BETWEEN c.StartDate AND c.EndDate
          AND p.PurchaseDateTime BETWEEN c.StartDate AND c.EndDate
          AND e.EventDateTime >= p.PurchaseDateTime
          AND e.EventDateTime <= LOCALTIMESTAMP
    ),
    event_agg AS (
        SELECT ProgressID,
               MIN(EventDateTime) FILTER (WHERE accumulated >= TargetValue) AS completed_at,
               COUNT(PurchaseID) FILTER (WHERE EventDateTime <= first_reward_at) AS purchases_before_reward,
               COUNT(DISTINCT PartnerID) AS partner_count
        FROM valid_events
        GROUP BY ProgressID
    ),
    campaign_metrics AS (
        SELECT c.CampaignID, c.CampaignName,
               COUNT(cp.ProgressID) AS participant_count,
               COUNT(ea.completed_at) AS completed_count,
               COALESCE(SUM(r.awarded), 0) AS awarded_bonuses,
               AVG(ea.completed_at - c.StartDate) AS avg_time_to_goal,
               AVG(COALESCE(ea.purchases_before_reward, 0)) FILTER (WHERE r.first_reward_at IS NOT NULL)
                   AS avg_purchases_before_reward,
               COUNT(*) FILTER (WHERE ea.partner_count > 1) AS multi_partner_participants
        FROM Campaign c
        LEFT JOIN CampaignProgress cp ON cp.CampaignID = c.CampaignID
        LEFT JOIN rewards r ON r.ProgressID = cp.ProgressID
        LEFT JOIN event_agg ea ON ea.ProgressID = cp.ProgressID
        GROUP BY c.CampaignID, c.CampaignName
    ),
    percentages AS (
        SELECT *,
               COALESCE(100.0 * completed_count / NULLIF(participant_count, 0), 0) AS completion_pct,
               COALESCE(100.0 * multi_partner_participants / NULLIF(participant_count, 0), 0)
                   AS multi_partner_pct
        FROM campaign_metrics
    )
    SELECT CampaignID, CampaignName, participant_count, completed_count, awarded_bonuses,
           avg_time_to_goal, ROUND(completion_pct, 2) AS completion_pct,
           ROUND(avg_purchases_before_reward, 2) AS avg_purchases_before_reward,
           ROUND(multi_partner_pct, 2) AS multi_partner_pct,
           DENSE_RANK() OVER (ORDER BY completion_pct DESC, awarded_bonuses DESC) AS campaign_rank
    FROM percentages
)
SELECT 'Запрос 4' AS query_name, COUNT(*) AS diff_rows
FROM (
    (SELECT * FROM orig EXCEPT ALL SELECT * FROM opt)
    UNION ALL
    (SELECT * FROM opt EXCEPT ALL SELECT * FROM orig)
) diff;


-- Проверка эквивалентности Запроса 5
WITH orig AS (
    WITH approved AS (
        SELECT s.*, DATE_TRUNC('month', PeriodEnd)::date AS month_start
        FROM Settlement s
        WHERE Status IN ('Утвержден', 'Закрыт')
          AND PeriodEnd < (DATE_TRUNC('month', CURRENT_DATE) + INTERVAL '1 month')::date
    ),
    cross_redemptions AS (
        SELECT s.SettlementID, SUM(d.DeductedAmount) AS used_at_b
        FROM LotDeduction d
        JOIN BonusLot l USING (LotID)
        JOIN BonusTransaction earned ON earned.TransactionID = l.TransactionID
        JOIN BonusTransaction spent ON spent.TransactionID = d.TransactionID
        JOIN approved s ON s.SettlementID = COALESCE(d.SettlementID, spent.SettlementID)
        LEFT JOIN Purchase sale ON sale.PurchaseID = spent.PurchaseID
        WHERE earned.PartnerID = s.PartnerAID AND earned.OperationType = 'Начисление'
          AND spent.PartnerID = s.PartnerBID AND spent.OperationType = 'Списание'
          AND sale.Status IS DISTINCT FROM 'Отменена'
          AND d.DeductionDateTime >= l.AccrualDate AND d.DeductionDateTime < l.ExpirationDate
        GROUP BY s.SettlementID
    ),
    operation_links AS (
        SELECT SettlementID, TransactionID FROM BonusTransaction WHERE SettlementID IS NOT NULL
        UNION
        SELECT SettlementID, TransactionID FROM LotDeduction WHERE SettlementID IS NOT NULL
    ),
    operation_monthly AS (
        SELECT s.PartnerAID, s.PartnerBID, s.month_start, COUNT(DISTINCT o.TransactionID) AS operation_count
        FROM approved s
        JOIN operation_links o USING (SettlementID)
        GROUP BY s.PartnerAID, s.PartnerBID, s.month_start
    ),
    settlement_monthly AS (
        SELECT s.PartnerAID, s.PartnerBID, s.month_start,
               SUM(s.TotalAccruedAmount) AS accrued_at_a,
               SUM(COALESCE(r.used_at_b, 0)) AS used_at_b,
               SUM(ABS(s.TotalNetAmount)) AS new_obligations,
               SUM(s.TotalNetAmount) AS signed_obligations
        FROM approved s
        LEFT JOIN cross_redemptions r USING (SettlementID)
        GROUP BY s.PartnerAID, s.PartnerBID, s.month_start
    ),
    payment_history AS (
        SELECT s.PartnerAID, s.PartnerBID,
               GREATEST(s.month_start, DATE_TRUNC('month', p.PaymentDateTime)::date) AS month_start,
               s.TotalNetAmount, p.Amount,
               COALESCE(SUM(p.Amount) OVER (
                   PARTITION BY s.SettlementID ORDER BY p.PaymentDateTime, p.PaymentID
                   ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
               ), 0) AS paid_before
        FROM approved s
        JOIN SettlementPayment p USING (SettlementID)
        WHERE p.CurrentStatus = 'Исполнен' AND p.Currency = 'RUB'
          AND p.PaymentDateTime <= LOCALTIMESTAMP
          AND ((s.TotalNetAmount > 0 AND p.PayerPartnerID = s.PartnerAID AND p.ReceiverPartnerID = s.PartnerBID)
            OR (s.TotalNetAmount < 0 AND p.PayerPartnerID = s.PartnerBID AND p.ReceiverPartnerID = s.PartnerAID))
    ),
    applied_payments AS (
        SELECT *, LEAST(Amount, GREATEST(ABS(TotalNetAmount) - paid_before, 0)) AS paid
        FROM payment_history
    ),
    payments_monthly AS (
        SELECT PartnerAID, PartnerBID, month_start,
               SUM(paid) AS paid_debt, SUM(SIGN(TotalNetAmount) * paid) AS signed_paid_debt
        FROM applied_payments
        GROUP BY PartnerAID, PartnerBID, month_start
    ),
    first_months AS (
        SELECT PartnerAID, PartnerBID, MIN(month_start) AS first_month
        FROM approved
        GROUP BY PartnerAID, PartnerBID
    ),
    monthly AS (
        SELECT f.PartnerAID, f.PartnerBID, g.month_start::date AS month_start,
               COALESCE(s.accrued_at_a, 0) AS accrued_at_a, COALESCE(s.used_at_b, 0) AS used_at_b,
               COALESCE(o.operation_count, 0) AS operation_count,
               COALESCE(s.new_obligations, 0) AS new_obligations,
               COALESCE(p.paid_debt, 0) AS paid_debt,
               COALESCE(s.signed_obligations, 0) - COALESCE(p.signed_paid_debt, 0) AS signed_change
        FROM first_months f
        CROSS JOIN LATERAL GENERATE_SERIES(
            f.first_month::timestamp, DATE_TRUNC('month', LOCALTIMESTAMP), INTERVAL '1 month'
        ) g(month_start)
        LEFT JOIN settlement_monthly s ON (s.PartnerAID, s.PartnerBID, s.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
        LEFT JOIN payments_monthly p ON (p.PartnerAID, p.PartnerBID, p.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
        LEFT JOIN operation_monthly o ON (o.PartnerAID, o.PartnerBID, o.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
    ),
    balances AS (
        SELECT *,
               SUM(new_obligations - paid_debt) OVER month_window AS unpaid_debt,
               SUM(signed_change) OVER month_window AS running_net_balance
        FROM monthly
        WINDOW month_window AS (
            PARTITION BY PartnerAID, PartnerBID ORDER BY month_start ROWS UNBOUNDED PRECEDING
        )
    ),
    compared AS (
        SELECT *, unpaid_debt - LAG(unpaid_debt, 1, 0::numeric)
                   OVER (PARTITION BY PartnerAID, PartnerBID ORDER BY month_start) AS debt_change
        FROM balances
    )
    SELECT c.PartnerAID, a.PartnerName AS partner_a, c.PartnerBID, b.PartnerName AS partner_b,
           c.month_start, c.accrued_at_a, c.used_at_b, c.operation_count, c.new_obligations,
           c.paid_debt, c.unpaid_debt, c.running_net_balance, c.debt_change
    FROM compared c
    JOIN Partner a ON a.PartnerID = c.PartnerAID
    JOIN Partner b ON b.PartnerID = c.PartnerBID
    WHERE c.unpaid_debt > 0
),
opt AS (
    WITH approved AS MATERIALIZED (
        SELECT s.SettlementID, s.PartnerAID, s.PartnerBID,
               s.TotalAccruedAmount, s.TotalNetAmount,
               DATE_TRUNC('month', s.PeriodEnd)::date AS month_start
        FROM Settlement s
        WHERE s.Status IN ('Утвержден', 'Закрыт')
          AND s.PeriodEnd < (DATE_TRUNC('month', CURRENT_DATE) + INTERVAL '1 month')::date
    ),
    settled_redemptions AS (
        SELECT s.SettlementID, s.PartnerAID, d.LotID,
               d.DeductedAmount, d.DeductionDateTime, spent.PurchaseID
        FROM approved s
        JOIN LotDeduction d ON d.SettlementID = s.SettlementID
        JOIN BonusTransaction spent ON spent.TransactionID = d.TransactionID
        WHERE spent.PartnerID = s.PartnerBID AND spent.OperationType = 'Списание'
        UNION ALL
        SELECT s.SettlementID, s.PartnerAID, d.LotID,
               d.DeductedAmount, d.DeductionDateTime, spent.PurchaseID
        FROM approved s
        JOIN BonusTransaction spent ON spent.SettlementID = s.SettlementID
        JOIN LotDeduction d ON d.TransactionID = spent.TransactionID
        WHERE d.SettlementID IS NULL AND spent.PartnerID = s.PartnerBID AND spent.OperationType = 'Списание'
    ),
    cross_redemptions AS (
        SELECT sr.SettlementID, SUM(sr.DeductedAmount) AS used_at_b
        FROM settled_redemptions sr
        JOIN BonusLot l ON l.LotID = sr.LotID
        JOIN BonusTransaction earned ON earned.TransactionID = l.TransactionID
        WHERE earned.PartnerID = sr.PartnerAID AND earned.OperationType = 'Начисление'
          AND sr.DeductionDateTime >= l.AccrualDate AND sr.DeductionDateTime < l.ExpirationDate
          AND NOT EXISTS (
              SELECT 1 FROM Purchase sale
              WHERE sale.PurchaseID = sr.PurchaseID AND sale.Status = 'Отменена'
          )
        GROUP BY sr.SettlementID
    ),
    operation_links AS (
        SELECT SettlementID, TransactionID FROM BonusTransaction WHERE SettlementID IS NOT NULL
        UNION ALL
        SELECT SettlementID, TransactionID FROM LotDeduction WHERE SettlementID IS NOT NULL
    ),
    operation_monthly AS (
        SELECT s.PartnerAID, s.PartnerBID, s.month_start, COUNT(DISTINCT o.TransactionID) AS operation_count
        FROM approved s
        JOIN operation_links o USING (SettlementID)
        GROUP BY s.PartnerAID, s.PartnerBID, s.month_start
    ),
    settlement_monthly AS (
        SELECT s.PartnerAID, s.PartnerBID, s.month_start,
               SUM(s.TotalAccruedAmount) AS accrued_at_a,
               SUM(COALESCE(r.used_at_b, 0)) AS used_at_b,
               SUM(ABS(s.TotalNetAmount)) AS new_obligations,
               SUM(s.TotalNetAmount) AS signed_obligations
        FROM approved s
        LEFT JOIN cross_redemptions r USING (SettlementID)
        GROUP BY s.PartnerAID, s.PartnerBID, s.month_start
    ),
    payment_history AS (
        SELECT s.PartnerAID, s.PartnerBID,
               GREATEST(s.month_start, DATE_TRUNC('month', p.PaymentDateTime)::date) AS month_start,
               s.TotalNetAmount, p.Amount,
               COALESCE(SUM(p.Amount) OVER (
                   PARTITION BY s.SettlementID ORDER BY p.PaymentDateTime, p.PaymentID
                   ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
               ), 0) AS paid_before
        FROM approved s
        JOIN SettlementPayment p USING (SettlementID)
        WHERE p.CurrentStatus = 'Исполнен' AND p.Currency = 'RUB'
          AND p.PaymentDateTime <= LOCALTIMESTAMP
          AND ((s.TotalNetAmount > 0 AND p.PayerPartnerID = s.PartnerAID AND p.ReceiverPartnerID = s.PartnerBID)
            OR (s.TotalNetAmount < 0 AND p.PayerPartnerID = s.PartnerBID AND p.ReceiverPartnerID = s.PartnerAID))
    ),
    applied_payments AS (
        SELECT *, LEAST(Amount, GREATEST(ABS(TotalNetAmount) - paid_before, 0)) AS paid
        FROM payment_history
    ),
    payments_monthly AS (
        SELECT PartnerAID, PartnerBID, month_start,
               SUM(paid) AS paid_debt, SUM(SIGN(TotalNetAmount) * paid) AS signed_paid_debt
        FROM applied_payments
        GROUP BY PartnerAID, PartnerBID, month_start
    ),
    first_months AS (
        SELECT PartnerAID, PartnerBID, MIN(month_start) AS first_month
        FROM approved
        GROUP BY PartnerAID, PartnerBID
    ),
    monthly AS (
        SELECT f.PartnerAID, f.PartnerBID, g.month_start::date AS month_start,
               COALESCE(s.accrued_at_a, 0) AS accrued_at_a, COALESCE(s.used_at_b, 0) AS used_at_b,
               COALESCE(o.operation_count, 0) AS operation_count,
               COALESCE(s.new_obligations, 0) AS new_obligations,
               COALESCE(p.paid_debt, 0) AS paid_debt,
               COALESCE(s.signed_obligations, 0) - COALESCE(p.signed_paid_debt, 0) AS signed_change
        FROM first_months f
        CROSS JOIN LATERAL GENERATE_SERIES(
            f.first_month::timestamp, DATE_TRUNC('month', LOCALTIMESTAMP), INTERVAL '1 month'
        ) g(month_start)
        LEFT JOIN settlement_monthly s ON (s.PartnerAID, s.PartnerBID, s.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
        LEFT JOIN payments_monthly p ON (p.PartnerAID, p.PartnerBID, p.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
        LEFT JOIN operation_monthly o ON (o.PartnerAID, o.PartnerBID, o.month_start) = (f.PartnerAID, f.PartnerBID, g.month_start)
    ),
    balances AS (
        SELECT *,
               SUM(new_obligations - paid_debt) OVER month_window AS unpaid_debt,
               SUM(signed_change) OVER month_window AS running_net_balance
        FROM monthly
        WINDOW month_window AS (
            PARTITION BY PartnerAID, PartnerBID ORDER BY month_start ROWS UNBOUNDED PRECEDING
        )
    ),
    compared AS (
        SELECT *, unpaid_debt - LAG(unpaid_debt, 1, 0::numeric)
                   OVER (PARTITION BY PartnerAID, PartnerBID ORDER BY month_start) AS debt_change
        FROM balances
    )
    SELECT c.PartnerAID, a.PartnerName AS partner_a, c.PartnerBID, b.PartnerName AS partner_b,
           c.month_start, c.accrued_at_a, c.used_at_b, c.operation_count, c.new_obligations,
           c.paid_debt, c.unpaid_debt, c.running_net_balance, c.debt_change
    FROM compared c
    JOIN Partner a ON a.PartnerID = c.PartnerAID
    JOIN Partner b ON b.PartnerID = c.PartnerBID
    WHERE c.unpaid_debt > 0
)
SELECT 'Запрос 5' AS query_name, COUNT(*) AS diff_rows
FROM (
    (SELECT * FROM orig EXCEPT ALL SELECT * FROM opt)
    UNION ALL
    (SELECT * FROM opt EXCEPT ALL SELECT * FROM orig)
) diff;