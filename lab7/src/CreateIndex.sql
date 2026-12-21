DROP INDEX IF EXISTS
    idx_bt_campaign_rewards,
    idx_cpe_progress_dt_id,
    idx_ld_settlement_cov,
    idx_ld_tx_cov,
    idx_bt_settlement_cov,
    idx_purchase_cancelled;

CREATE INDEX idx_bt_campaign_rewards
    ON BonusTransaction (ProgressID, OperationDateTime)
    INCLUDE (BonusAmount)
    WHERE ProgressID IS NOT NULL
      AND OperationType = 'Начисление'
      AND BonusAmount > 0;

CREATE INDEX idx_cpe_progress_dt_id
    ON CampaignProgressEvent (ProgressID, EventDateTime, EventID)
    INCLUDE (PurchaseID, ContributionAmount);

CREATE INDEX idx_ld_settlement_cov
    ON LotDeduction (SettlementID, TransactionID)
    INCLUDE (LotID, DeductedAmount, DeductionDateTime)
    WHERE SettlementID IS NOT NULL;

CREATE INDEX idx_ld_tx_cov
    ON LotDeduction (TransactionID)
    INCLUDE (LotID, DeductedAmount, DeductionDateTime, SettlementID);

CREATE INDEX idx_bt_settlement_cov
    ON BonusTransaction (SettlementID, TransactionID)
    INCLUDE (PartnerID, OperationType, PurchaseID)
    WHERE SettlementID IS NOT NULL;


CREATE INDEX idx_purchase_cancelled
    ON Purchase (PurchaseID)
    WHERE Status = 'Отменена';

VACUUM ANALYZE;
