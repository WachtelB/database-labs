-- 1. Начисление и использование бонусов по партнёрам и месяцам.

WITH purchase_operations AS (
    SELECT p.PurchaseID, p.PartnerID, p.Status, bt.OperationDateTime,
           bt.OperationType, bt.BonusAmount
    FROM BonusTransaction bt
    LEFT JOIN PurchaseRuleApplication pra ON pra.RuleApplicationID = bt.RuleApplicationID
    LEFT JOIN LoyaltyRule lr ON lr.RuleID = pra.RuleID
    JOIN Purchase p ON p.PurchaseID = COALESCE(bt.PurchaseID, pra.PurchaseID)
    WHERE bt.ProgressID IS NULL
      AND bt.OperationType IN ('Начисление', 'Списание', 'СтSорно')
      AND (pra.RuleApplicationID IS NULL
           OR (pra.PurchaseID = p.PurchaseID
               AND (bt.OperationType = lr.OperationType OR bt.OperationType = 'Сторно')))
),
purchase_bonuses AS (
    SELECT PurchaseID,
           COALESCE(SUM(BonusAmount) FILTER (WHERE OperationType = 'Начисление'), 0) AS accrued,
           COALESCE(SUM(ABS(BonusAmount)) FILTER (WHERE OperationType = 'Списание'), 0) AS spent
    FROM purchase_operations
    GROUP BY PurchaseID
),
sales AS (
    SELECT p.PartnerID, DATE_TRUNC('month', p.PurchaseDateTime)::date AS month_start,
           COUNT(*) AS purchase_count, SUM(p.Amount) AS sales_amount,
           AVG(COALESCE(b.accrued, 0)) AS avg_accrued_per_purchase,
           COUNT(*) FILTER (WHERE b.spent > 0) AS purchases_with_bonus
    FROM Purchase p
    LEFT JOIN purchase_bonuses b USING (PurchaseID)
    WHERE p.Status = 'Проведена'
    GROUP BY p.PartnerID, DATE_TRUNC('month', p.PurchaseDateTime)
),
movements AS (
    SELECT PartnerID, DATE_TRUNC('month', OperationDateTime)::date AS month_start,
           SUM(BonusAmount) FILTER (WHERE OperationType = 'Начисление') AS accrued,
           SUM(ABS(BonusAmount)) FILTER (WHERE OperationType = 'Списание') AS spent,
           SUM(-BonusAmount) FILTER (
               WHERE OperationType = 'Сторно' AND Status = 'Отменена' AND BonusAmount < 0
           ) AS reversed_accrual,
           SUM(BonusAmount) FILTER (
               WHERE OperationType = 'Сторно' AND Status = 'Отменена' AND BonusAmount > 0
           ) AS refunded_spend
    FROM purchase_operations
    GROUP BY PartnerID, DATE_TRUNC('month', OperationDateTime)
),
activity_months AS (
    SELECT month_start FROM sales
    UNION ALL
    SELECT month_start FROM movements
),
bounds AS (
    SELECT MIN(month_start) AS first_month, MAX(month_start) AS last_month
    FROM activity_months
),
monthly AS (
    SELECT p.PartnerID, p.PartnerName, g.month_start::date AS month_start,
           COALESCE(s.purchase_count, 0) AS purchase_count,
           COALESCE(s.sales_amount, 0) AS sales_amount,
           COALESCE(m.accrued, 0) AS accrued, COALESCE(m.spent, 0) AS spent,
           COALESCE(m.reversed_accrual, 0) AS reversed_accrual,
           COALESCE(m.refunded_spend, 0) AS refunded_spend,
           ROUND(s.avg_accrued_per_purchase, 2) AS avg_accrued_per_purchase,
           ROUND(100.0 * s.purchases_with_bonus / NULLIF(s.purchase_count, 0), 2)
               AS purchases_with_bonus_pct
    FROM Partner p
    CROSS JOIN bounds b
    CROSS JOIN LATERAL GENERATE_SERIES(
        b.first_month::timestamp, b.last_month::timestamp, INTERVAL '1 month'
    ) AS g(month_start)
    LEFT JOIN sales s ON s.PartnerID = p.PartnerID AND s.month_start = g.month_start
    LEFT JOIN movements m ON m.PartnerID = p.PartnerID AND m.month_start = g.month_start
),
net_monthly AS (
    SELECT *, accrued - reversed_accrual AS net_accrued, spent - refunded_spend AS net_spent
    FROM monthly
),
compared AS (
    SELECT *, LAG(net_accrued) OVER (PARTITION BY PartnerID ORDER BY month_start) AS prev_accrued
    FROM net_monthly
)
SELECT PartnerID, PartnerName, month_start, purchase_count, sales_amount,
       accrued, spent, reversed_accrual + refunded_spend AS cancelled_bonuses,
       reversed_accrual, refunded_spend, net_accrued, net_spent,
       avg_accrued_per_purchase, purchases_with_bonus_pct,
       net_accrued - prev_accrued AS accrual_change,
       ROUND(100 * (net_accrued - prev_accrued) / NULLIF(prev_accrued, 0), 2) AS accrual_change_pct,
       DENSE_RANK() OVER (PARTITION BY month_start ORDER BY net_accrued DESC) AS partner_rank
FROM compared
ORDER BY month_start, partner_rank, PartnerID;


-- 2. Бонусные лоты и сгорание на момент запуска.

WITH params AS (
    SELECT LOCALTIMESTAMP AS as_of
),
lot_activity AS (
    SELECT l.LotID, l.MemberID, l.InitialAmount, l.ExpirationDate, p.as_of,
           COALESCE(SUM(d.DeductedAmount) FILTER (WHERE a.is_use), 0) AS spent,
           COALESCE(SUM(d.DeductedAmount) FILTER (
               WHERE bt.OperationType = 'Сторно' AND bt.BonusAmount < 0
           ), 0) AS reversed,
           COALESCE(SUM(d.DeductedAmount) FILTER (WHERE bt.OperationType = 'Сгорание'), 0)
               AS recorded_expired,
           SUM(d.DeductionDateTime - l.AccrualDate) FILTER (WHERE a.is_use) AS use_duration,
           COUNT(*) FILTER (WHERE a.is_use) AS use_count
    FROM BonusLot l
    CROSS JOIN params p
    LEFT JOIN LotDeduction d ON d.LotID = l.LotID
                             AND d.DeductionDateTime >= l.AccrualDate
                             AND d.DeductionDateTime <= p.as_of
    LEFT JOIN BonusTransaction bt ON bt.TransactionID = d.TransactionID
    LEFT JOIN Purchase pp ON pp.PurchaseID = bt.PurchaseID
    CROSS JOIN LATERAL (
        SELECT bt.OperationType = 'Списание'
               AND pp.Status IS DISTINCT FROM 'Отменена'
               AND d.DeductionDateTime < l.ExpirationDate AS is_use
    ) a
    WHERE l.AccrualDate <= p.as_of
    GROUP BY l.LotID, p.as_of
),
lot_balances AS (
    SELECT *, GREATEST(InitialAmount - spent - reversed, 0) AS unused
    FROM lot_activity
),
member_lots AS (
    SELECT MemberID, COUNT(*) AS lot_count, SUM(InitialAmount) AS accrued,
           SUM(spent) AS spent,
           SUM(CASE WHEN ExpirationDate <= as_of THEN unused
                    ELSE LEAST(recorded_expired, unused) END) AS expired,
           SUM(use_duration) / NULLIF(SUM(use_count), 0)::double precision AS avg_time_to_use,
           COALESCE(SUM(GREATEST(unused - recorded_expired, 0)) FILTER (
               WHERE ExpirationDate > as_of AND ExpirationDate <= as_of + INTERVAL '30 days'
           ), 0) AS expiring_in_30_days
    FROM lot_balances
    GROUP BY MemberID
)
SELECT m.MemberID, m.FullName, l.lot_count, l.accrued, l.spent, l.expired,
       ROUND(100 * l.expired / l.accrued, 2) AS expired_pct,
       l.avg_time_to_use, l.expiring_in_30_days
FROM member_lots l
JOIN Member m USING (MemberID)
WHERE l.expired > 0.20 * l.accrued
ORDER BY l.expired / l.accrued DESC, m.MemberID;


-- 3. История уровней, покупки в каждом периоде и рейтинг за последний год.

WITH params AS (
    SELECT LOCALTIMESTAMP AS as_of
),
history AS (
    SELECT h.MemberID, h.TierID, t.TierName, t.ThresholdValue,
           h.StartDate, h.EndDate, p.as_of,
           LEAD(h.StartDate) OVER (PARTITION BY h.MemberID ORDER BY h.StartDate) AS next_start,
           LAG(t.TierName) OVER (PARTITION BY h.MemberID ORDER BY h.StartDate) AS prev_tier,
           LAG(t.ThresholdValue) OVER (PARTITION BY h.MemberID ORDER BY h.StartDate)
               AS prev_threshold
    FROM MemberTierHistory h
    JOIN Tier t USING (TierID)
    CROSS JOIN params p
    WHERE h.StartDate <= p.as_of
),
periods AS (
    SELECT *, LEAST(EndDate, next_start, as_of) AS effective_end
    FROM history
),
purchase_accruals AS (
    SELECT COALESCE(bt.PurchaseID, a.PurchaseID) AS PurchaseID, SUM(bt.BonusAmount) AS accrued
    FROM BonusTransaction bt
    LEFT JOIN PurchaseRuleApplication a USING (RuleApplicationID)
    CROSS JOIN params p
    WHERE bt.OperationType = 'Начисление' AND bt.ProgressID IS NULL
      AND bt.OperationDateTime <= p.as_of
    GROUP BY COALESCE(bt.PurchaseID, a.PurchaseID)
),
period_totals AS (
    SELECT h.MemberID, h.TierName, h.StartDate, h.effective_end, h.prev_tier,
           h.ThresholdValue, h.prev_threshold,
           COUNT(p.PurchaseID) AS purchase_count, COALESCE(SUM(p.Amount), 0) AS purchase_sum,
           ROUND(AVG(COALESCE(a.accrued, 0)) FILTER (WHERE p.PurchaseID IS NOT NULL), 2)
               AS avg_accrued_per_purchase
    FROM periods h
    LEFT JOIN Purchase p ON p.MemberID = h.MemberID AND p.Status = 'Проведена'
                         AND p.PurchaseDateTime >= h.StartDate
                         AND p.PurchaseDateTime < h.effective_end
    LEFT JOIN purchase_accruals a ON a.PurchaseID = p.PurchaseID
    GROUP BY h.MemberID, h.TierName, h.StartDate, h.effective_end, h.prev_tier,
             h.ThresholdValue, h.prev_threshold
),
compared AS (
    SELECT *,
           LAG(purchase_count) OVER (PARTITION BY MemberID ORDER BY StartDate) AS prev_count,
           COUNT(*) FILTER (WHERE ThresholdValue > prev_threshold)
               OVER (PARTITION BY MemberID) AS upgrades,
           COUNT(*) FILTER (WHERE ThresholdValue < prev_threshold)
               OVER (PARTITION BY MemberID) AS downgrades
    FROM period_totals
),
annual_sales AS (
    SELECT m.MemberID, COALESCE(SUM(p.Amount), 0) AS annual_purchase_sum
    FROM Member m
    CROSS JOIN params t
    LEFT JOIN Purchase p ON p.MemberID = m.MemberID AND p.Status = 'Проведена'
                         AND p.PurchaseDateTime >= t.as_of - INTERVAL '1 year'
                         AND p.PurchaseDateTime < t.as_of
    GROUP BY m.MemberID
),
annual_ranking AS (
    SELECT *, DENSE_RANK() OVER (ORDER BY annual_purchase_sum DESC) AS annual_rank
    FROM annual_sales
)
SELECT m.MemberID, m.FullName, h.prev_tier, h.TierName, h.StartDate AS tier_start,
       h.effective_end AS tier_end, h.effective_end - h.StartDate AS tier_duration,
       h.purchase_count, h.purchase_sum, h.avg_accrued_per_purchase,
       h.purchase_count - h.prev_count AS purchase_count_change,
       ROUND(100.0 * (h.purchase_count - h.prev_count) / NULLIF(h.prev_count, 0), 2)
           AS purchase_count_change_pct,
       COALESCE(h.upgrades, 0) AS upgrades, COALESCE(h.downgrades, 0) AS downgrades,
       r.annual_purchase_sum, r.annual_rank
FROM Member m
JOIN annual_ranking r USING (MemberID)
LEFT JOIN compared h USING (MemberID)
ORDER BY r.annual_rank, m.MemberID, h.StartDate;


-- 4. Эффективность маркетинговых кампаний.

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
ORDER BY campaign_rank, CampaignID;


-- 5. Взаиморасчёты и непогашенная задолженность по парам партнёров.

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
      AND ((s.TotalNetAmount > 0 AND p.PayerPartnerID = s.PartnerAID
                                 AND p.ReceiverPartnerID = s.PartnerBID)
        OR (s.TotalNetAmount < 0 AND p.PayerPartnerID = s.PartnerBID
                                 AND p.ReceiverPartnerID = s.PartnerAID))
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
    LEFT JOIN settlement_monthly s ON (s.PartnerAID, s.PartnerBID, s.month_start) =
                                      (f.PartnerAID, f.PartnerBID, g.month_start)
    LEFT JOIN payments_monthly p ON (p.PartnerAID, p.PartnerBID, p.month_start) =
                                    (f.PartnerAID, f.PartnerBID, g.month_start)
    LEFT JOIN operation_monthly o ON (o.PartnerAID, o.PartnerBID, o.month_start) =
                                     (f.PartnerAID, f.PartnerBID, g.month_start)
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
ORDER BY c.unpaid_debt DESC, c.month_start DESC, c.PartnerAID, c.PartnerBID;
