CREATE TABLE IF NOT EXISTS CampaignPolicy (
    CampaignID BIGINT PRIMARY KEY REFERENCES Campaign (CampaignID) ON DELETE CASCADE,
    Measure VARCHAR(20) NOT NULL CHECK (Measure IN ('Покупки', 'Сумма', 'Партнёры')),
    TargetValue NUMERIC(12, 2) NOT NULL CHECK (TargetValue > 0),
    PartnerID BIGINT REFERENCES Partner (PartnerID),
    RewardLifetimeDays INT NOT NULL DEFAULT 90 CHECK (RewardLifetimeDays > 0)
);

INSERT INTO CampaignPolicy (CampaignID, Measure, TargetValue, PartnerID)
SELECT c.CampaignID, 'Партнёры', 2, NULL
FROM Campaign c
WHERE c.CampaignName = 'Кофе и Книги весной'
ON CONFLICT (CampaignID) DO NOTHING;

INSERT INTO CampaignPolicy (CampaignID, Measure, TargetValue, PartnerID)
SELECT c.CampaignID, 'Сумма', 5000, p.PartnerID
FROM Campaign c
JOIN Partner p ON p.RegNumber = '1027700778899'
WHERE c.CampaignName = 'Спортивный марафон'
ON CONFLICT (CampaignID) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_bonuslot_member_exp ON BonusLot (MemberID, ExpirationDate);
CREATE INDEX IF NOT EXISTS idx_bonustx_purchase ON BonusTransaction (PurchaseID);
CREATE INDEX IF NOT EXISTS idx_bonustx_progress ON BonusTransaction (ProgressID);
CREATE INDEX IF NOT EXISTS idx_bonustx_settlement ON BonusTransaction (SettlementID);
CREATE INDEX IF NOT EXISTS idx_lotdeduction_tx ON LotDeduction (TransactionID);
CREATE INDEX IF NOT EXISTS idx_lotdeduction_settlement ON LotDeduction (SettlementID);
CREATE INDEX IF NOT EXISTS idx_loyaltyrule_contract ON LoyaltyRule (ContractID, OperationType, Status);
CREATE INDEX IF NOT EXISTS idx_partnercontract_partner ON PartnerContract (PartnerID);

CREATE OR REPLACE FUNCTION get_member_tier_at(
    p_member_id BIGINT,
    p_at TIMESTAMP
)
RETURNS INT
LANGUAGE plpgsql
AS $$
DECLARE
    v_tier_id INT;
BEGIN
    SELECT TierID
    INTO v_tier_id
    FROM MemberTierHistory
    WHERE MemberID = p_member_id
      AND StartDate <= p_at
      AND (EndDate IS NULL OR EndDate >= p_at)
    ORDER BY StartDate DESC
    LIMIT 1;

    IF NOT FOUND THEN
        SELECT TierID
        INTO v_tier_id
        FROM Tier
        WHERE TierName = 'Базовый';
    END IF;

    RETURN v_tier_id;
END;
$$;