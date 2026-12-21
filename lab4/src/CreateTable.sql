DROP SCHEMA public CASCADE;
CREATE SCHEMA public;

CREATE TABLE Member (
    MemberID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    FullName VARCHAR(150) NOT NULL,
    Email VARCHAR(100) NOT NULL,
    Phone VARCHAR(20) NOT NULL,
    RegistrationDate DATE NOT NULL,
    CurrentTierName VARCHAR(50) NOT NULL DEFAULT 'Базовый',
    Status VARCHAR(20) NOT NULL DEFAULT 'Активен',
    CONSTRAINT PK_Member PRIMARY KEY (MemberID),
    CONSTRAINT AK1_Member_Email UNIQUE (Email),
    CONSTRAINT AK2_Member_Phone UNIQUE (Phone),
    CONSTRAINT CHK_Member_Status CHECK (Status IN ('Активен', 'Заблокирован', 'Архивный'))
);

CREATE TABLE Partner (
    PartnerID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    PartnerName VARCHAR(150) NOT NULL,
    RegNumber VARCHAR(30) NOT NULL,
    LegalDetails TEXT NOT NULL,
    ContactInfo VARCHAR(150) NOT NULL,
    CooperationTerms TEXT NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Активен',
    CONSTRAINT PK_Partner PRIMARY KEY (PartnerID),
    CONSTRAINT AK1_Partner_RegNumber UNIQUE (RegNumber),
    CONSTRAINT CHK_Partner_Status CHECK (Status IN ('Активен', 'Приостановлен', 'Отключен'))
);

CREATE TABLE Tier (
    TierID INT NOT NULL GENERATED ALWAYS AS IDENTITY,
    TierName VARCHAR(50) NOT NULL,
    ThresholdValue DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    AccrualRate DECIMAL(5, 2) NOT NULL DEFAULT 1.00,
    Privileges TEXT NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Активен',
    CONSTRAINT PK_Tier PRIMARY KEY (TierID),
    CONSTRAINT AK1_Tier_TierName UNIQUE (TierName),
    CONSTRAINT CHK_Tier_Threshold CHECK (ThresholdValue >= 0),
    CONSTRAINT CHK_Tier_AccrualRate CHECK (AccrualRate >= 0),
    CONSTRAINT CHK_Tier_Status CHECK (Status IN ('Активен', 'Архивный'))
);

CREATE TABLE Campaign (
    CampaignID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    CampaignName VARCHAR(150) NOT NULL,
    StartDate TIMESTAMP NOT NULL,
    EndDate TIMESTAMP NOT NULL,
    ParticipationConditions TEXT NOT NULL,
    RewardAmount DECIMAL(12, 2) NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Активна',
    CONSTRAINT PK_Campaign PRIMARY KEY (CampaignID),
    CONSTRAINT AK1_Campaign_Name UNIQUE (CampaignName),
    CONSTRAINT CHK_Campaign_Dates CHECK (EndDate >= StartDate),
    CONSTRAINT CHK_Campaign_Reward CHECK (RewardAmount > 0),
    CONSTRAINT CHK_Campaign_Status CHECK (Status IN ('Планируется', 'Активна', 'Завершена', 'Отменена'))
);

CREATE TABLE PartnerContract (
    ContractID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    ContractNumber VARCHAR(50) NOT NULL,
    PartnerID BIGINT NOT NULL,
    SignDate DATE NOT NULL,
    StartDate DATE NOT NULL,
    EndDate DATE NULL,
    MainTerms TEXT NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Действует',
    CONSTRAINT PK_PartnerContract PRIMARY KEY (ContractID),
    CONSTRAINT AK1_PartnerContract_Number UNIQUE (ContractNumber),
    CONSTRAINT FK_PartnerContract_Partner FOREIGN KEY (PartnerID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_Contract_Dates CHECK (EndDate IS NULL OR EndDate >= StartDate),
    CONSTRAINT CHK_Contract_Status CHECK (Status IN ('Действует', 'Истек', 'Расторгнут'))
);

CREATE TABLE Card (
    CardID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    CardNumber VARCHAR(50) NOT NULL,
    MemberID BIGINT NOT NULL,
    IssueDate DATE NOT NULL,
    ExpirationDate DATE NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Активна',
    CONSTRAINT PK_Card PRIMARY KEY (CardID),
    CONSTRAINT AK1_Card_CardNumber UNIQUE (CardNumber),
    CONSTRAINT FK_Card_Member FOREIGN KEY (MemberID)
        REFERENCES Member (MemberID)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT CHK_Card_Dates CHECK (ExpirationDate > IssueDate),
    CONSTRAINT CHK_Card_Status CHECK (Status IN ('Активна', 'Заблокирована', 'Истекла'))
);

CREATE TABLE BonusAccount (
    MemberID BIGINT NOT NULL,
    OpenedDate  TIMESTAMP NOT NULL,
    CurrentBalance DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    Status VARCHAR(20) NOT NULL DEFAULT 'Открыт',
    CONSTRAINT PK_BonusAccount PRIMARY KEY (MemberID),
    CONSTRAINT FK_BonusAccount_Member FOREIGN KEY (MemberID)
        REFERENCES Member (MemberID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_BonusAccount_Balance CHECK (CurrentBalance >= 0.00),
    CONSTRAINT CHK_BonusAccount_Status CHECK (Status IN ('Открыт', 'Заморожен', 'Закрыт'))
);

CREATE TABLE MemberTierHistory (
    MemberID BIGINT NOT NULL,
    StartDate  TIMESTAMP NOT NULL,
    TierID INT NOT NULL,
    EndDate  TIMESTAMP NULL,
    PreviousTierValue VARCHAR(50) NULL,
    Responsible VARCHAR(100) NOT NULL DEFAULT 'Система',
    CONSTRAINT PK_MemberTierHistory PRIMARY KEY (MemberID, StartDate),
    CONSTRAINT FK_TierHistory_Member FOREIGN KEY (MemberID)
        REFERENCES Member (MemberID)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT FK_TierHistory_Tier FOREIGN KEY (TierID)
        REFERENCES Tier (TierID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_TierHistory_Dates CHECK (EndDate IS NULL OR EndDate >= StartDate)
);

CREATE TABLE LoyaltyRule (
    RuleID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    RuleCode VARCHAR(50) NOT NULL,
    TierID INT NOT NULL,
    ContractID BIGINT NOT NULL,
    RuleName VARCHAR(150) NOT NULL,
    OperationType VARCHAR(20) NOT NULL,
    PurchaseCategories VARCHAR(255) NOT NULL,
    ApplicationConditions TEXT NOT NULL,
    PercentageValue DECIMAL(5, 2) NOT NULL,
    LimitRestriction DECIMAL(12, 2) NOT NULL,
    Priority INT NOT NULL DEFAULT 1,
    StartDate  TIMESTAMP NOT NULL,
    EndDate  TIMESTAMP NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Активно',
    CONSTRAINT PK_LoyaltyRule PRIMARY KEY (RuleID),
    CONSTRAINT AK1_LoyaltyRule_Code UNIQUE (RuleCode),
    CONSTRAINT FK_LoyaltyRule_Tier FOREIGN KEY (TierID)
        REFERENCES Tier (TierID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_LoyaltyRule_Contract FOREIGN KEY (ContractID)
        REFERENCES PartnerContract (ContractID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_LoyaltyRule_OpType CHECK (OperationType IN ('Начисление', 'Списание')),
    CONSTRAINT CHK_LoyaltyRule_Percentage CHECK (PercentageValue >= 0 AND PercentageValue <= 100),
    CONSTRAINT CHK_LoyaltyRule_Limit CHECK (LimitRestriction >= 0),
    CONSTRAINT CHK_LoyaltyRule_Dates CHECK (EndDate >= StartDate),
    CONSTRAINT CHK_LoyaltyRule_Status CHECK (Status IN ('Активно', 'Неактивно', 'Архивное'))
);

CREATE TABLE Purchase (
    PurchaseID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    ExternalID VARCHAR(100) NOT NULL,
    MemberID BIGINT NOT NULL,
    PartnerID BIGINT NOT NULL,
    CardID BIGINT NULL,
    PurchaseDateTime TIMESTAMP NOT NULL,
    Amount DECIMAL(12, 2) NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'Проведена',
    CONSTRAINT PK_Purchase PRIMARY KEY (PurchaseID),
    CONSTRAINT AK2_Purchase_Member_Ext UNIQUE (MemberID, ExternalID),
    CONSTRAINT FK_Purchase_Member FOREIGN KEY (MemberID)
        REFERENCES Member (MemberID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Purchase_Partner FOREIGN KEY (PartnerID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Purchase_Card FOREIGN KEY (CardID)
        REFERENCES Card (CardID)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT CHK_Purchase_Amount CHECK (Amount > 0),
    CONSTRAINT CHK_Purchase_Status CHECK (Status IN ('Проведена', 'Отменена'))
);

CREATE TABLE PurchaseRuleApplication (
    RuleApplicationID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    PurchaseID BIGINT NOT NULL,
    RuleID BIGINT NOT NULL,
    CalculatedBonus DECIMAL(12, 2) NOT NULL,
    AppliedAt  TIMESTAMP NOT NULL,
    CONSTRAINT PK_PurchaseRuleApp PRIMARY KEY (RuleApplicationID),
    CONSTRAINT AK1_PurchaseRuleApp_Pair UNIQUE (PurchaseID, RuleID),
    CONSTRAINT FK_PurchaseRuleApp_Purchase FOREIGN KEY (PurchaseID)
        REFERENCES Purchase (PurchaseID)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT FK_PurchaseRuleApp_Rule FOREIGN KEY (RuleID)
        REFERENCES LoyaltyRule (RuleID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_PurchaseRuleApp_Bonus CHECK (CalculatedBonus >= 0)
);

CREATE TABLE CampaignProgress (
    ProgressID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    MemberID BIGINT NOT NULL,
    CampaignID BIGINT NOT NULL,
    CurrentValue DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    TargetValue DECIMAL(12, 2) NOT NULL,
    Status VARCHAR(20) NOT NULL DEFAULT 'В процессе',
    UpdatedAt  TIMESTAMP NOT NULL,
    CONSTRAINT PK_CampaignProgress PRIMARY KEY (ProgressID),
    CONSTRAINT AK1_CampaignProgress_MemberCampaign UNIQUE (MemberID, CampaignID),
    CONSTRAINT FK_CampaignProgress_Member FOREIGN KEY (MemberID)
        REFERENCES Member (MemberID)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT FK_CampaignProgress_Campaign FOREIGN KEY (CampaignID)
        REFERENCES Campaign (CampaignID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_CampaignProgress_Values CHECK (CurrentValue >= 0 AND TargetValue > 0),
    CONSTRAINT CHK_CampaignProgress_Status CHECK (Status IN ('В процессе', 'Выполнено', 'Вознаграждено'))
);

CREATE TABLE CampaignProgressEvent (
    EventID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    PurchaseID BIGINT NOT NULL,
    ProgressID BIGINT NOT NULL,
    ExternalEventCode VARCHAR(100) NOT NULL,
    EventDateTime TIMESTAMP NOT NULL,
    ContributionAmount DECIMAL(12, 2) NOT NULL,
    CONSTRAINT PK_CampaignProgressEvent PRIMARY KEY (EventID),
    CONSTRAINT AK1_Event_Progress_Purchase UNIQUE (ProgressID, PurchaseID),
    CONSTRAINT AK2_Event_ExternalCode UNIQUE (ExternalEventCode),
    CONSTRAINT FK_Event_Purchase FOREIGN KEY (PurchaseID)
        REFERENCES Purchase (PurchaseID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Event_Progress FOREIGN KEY (ProgressID)
        REFERENCES CampaignProgress (ProgressID)
        ON UPDATE CASCADE
        ON DELETE CASCADE,
    CONSTRAINT CHK_Event_Contribution CHECK (ContributionAmount > 0)
);

CREATE TABLE Settlement (
    SettlementID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    PartnerAID BIGINT NOT NULL,
    PartnerBID BIGINT NOT NULL,
    PeriodStart DATE NOT NULL,
    PeriodEnd DATE NOT NULL,
    TotalAccruedAmount DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    TotalDeductedAmount DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    TotalNetAmount DECIMAL(12, 2) NOT NULL DEFAULT 0.00,
    Status VARCHAR(20) NOT NULL DEFAULT 'Черновик',
    CONSTRAINT PK_Settlement PRIMARY KEY (SettlementID),
    CONSTRAINT FK_Settlement_PartnerA FOREIGN KEY (PartnerAID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Settlement_PartnerB FOREIGN KEY (PartnerBID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_Settlement_Partners CHECK (PartnerAID <> PartnerBID),
    CONSTRAINT CHK_Settlement_Dates CHECK (PeriodEnd >= PeriodStart),
    CONSTRAINT CHK_Settlement_Amounts CHECK (TotalAccruedAmount >= 0 AND TotalDeductedAmount >= 0),
    CONSTRAINT CHK_Settlement_Status CHECK (Status IN ('Черновик', 'Утвержден', 'Закрыт'))
);

CREATE TABLE SettlementPayment (
    PaymentID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    PayerPartnerID BIGINT NOT NULL,
    ReceiverPartnerID BIGINT NOT NULL,
    SettlementID BIGINT NOT NULL,
    PaymentDateTime TIMESTAMP NOT NULL,
    Amount DECIMAL(12, 2) NOT NULL,
    Currency CHAR(3) NOT NULL DEFAULT 'RUB',
    Purpose VARCHAR(255) NOT NULL,
    CurrentStatus VARCHAR(20) NOT NULL DEFAULT 'Исполнен',
    CONSTRAINT PK_SettlementPayment PRIMARY KEY (PaymentID),
    CONSTRAINT FK_Payment_Payer FOREIGN KEY (PayerPartnerID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Payment_Receiver FOREIGN KEY (ReceiverPartnerID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_Payment_Settlement FOREIGN KEY (SettlementID)
        REFERENCES Settlement (SettlementID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_Payment_Partners CHECK (PayerPartnerID <> ReceiverPartnerID),
    CONSTRAINT CHK_Payment_Amount CHECK (Amount > 0),
    CONSTRAINT CHK_Payment_Status CHECK (CurrentStatus IN ('В обработке', 'Исполнен', 'Отклонен'))
);

CREATE TABLE BonusTransaction (
    TransactionID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    MemberID BIGINT NOT NULL,
    PurchaseID BIGINT NULL,
    PartnerID BIGINT NULL,
    ProgressID BIGINT NULL,
    SettlementID BIGINT NULL,
    RuleApplicationID BIGINT NULL,
    OperationDateTime TIMESTAMP NOT NULL,
    OperationType VARCHAR(30) NOT NULL,
    BonusAmount DECIMAL(12, 2) NOT NULL,
    Reason VARCHAR(255) NOT NULL,
    BalanceAfter DECIMAL(12, 2) NOT NULL,
    CONSTRAINT PK_BonusTransaction PRIMARY KEY (TransactionID),
    CONSTRAINT FK_BonusTx_BonusAccount FOREIGN KEY (MemberID)
        REFERENCES BonusAccount (MemberID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_BonusTx_Purchase FOREIGN KEY (PurchaseID)
        REFERENCES Purchase (PurchaseID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_BonusTx_Partner FOREIGN KEY (PartnerID)
        REFERENCES Partner (PartnerID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_BonusTx_CampaignProgress FOREIGN KEY (ProgressID)
        REFERENCES CampaignProgress (ProgressID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_BonusTx_Settlement FOREIGN KEY (SettlementID)
        REFERENCES Settlement (SettlementID)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT FK_BonusTx_RuleApp FOREIGN KEY (RuleApplicationID)
        REFERENCES PurchaseRuleApplication (RuleApplicationID)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT CHK_BonusTx_OpType CHECK (OperationType IN ('Начисление', 'Списание', 'Сгорание', 'Сторно')),
    CONSTRAINT CHK_BonusTx_Amount CHECK (BonusAmount <> 0),
    CONSTRAINT CHK_BonusTx_BalanceAfter CHECK (BalanceAfter >= 0)
);

CREATE TABLE BonusLot (
    LotID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    TransactionID BIGINT NOT NULL,
    MemberID BIGINT NOT NULL,
    InitialAmount DECIMAL(12, 2) NOT NULL,
    RemainingAmount DECIMAL(12, 2) NOT NULL,
    AccrualDate  TIMESTAMP NOT NULL,
    ExpirationDate  TIMESTAMP NOT NULL,
    AccrualBasis VARCHAR(100) NOT NULL,
    CONSTRAINT PK_BonusLot PRIMARY KEY (LotID),
    CONSTRAINT AK1_BonusLot_Transaction UNIQUE (TransactionID),
    CONSTRAINT FK_BonusLot_Transaction FOREIGN KEY (TransactionID)
        REFERENCES BonusTransaction (TransactionID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_BonusLot_BonusAccount FOREIGN KEY (MemberID)
        REFERENCES BonusAccount (MemberID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT CHK_BonusLot_Amounts CHECK (InitialAmount > 0 AND RemainingAmount >= 0 AND RemainingAmount <= InitialAmount),
    CONSTRAINT CHK_BonusLot_Dates CHECK (ExpirationDate > AccrualDate)
);

CREATE TABLE LotDeduction (
    DeductionID BIGINT NOT NULL GENERATED ALWAYS AS IDENTITY,
    TransactionID BIGINT NOT NULL,
    LotID BIGINT NOT NULL,
    SettlementID BIGINT NULL,
    DocumentNumber VARCHAR(50) NOT NULL,
    DeductionDateTime TIMESTAMP NOT NULL,
    DeductedAmount DECIMAL(12, 2) NOT NULL,
    Reason VARCHAR(100) NOT NULL,
    Responsible VARCHAR(100) NOT NULL DEFAULT 'Система (FIFO)',
    CONSTRAINT PK_LotDeduction PRIMARY KEY (DeductionID),
    CONSTRAINT FK_LotDeduction_Transaction FOREIGN KEY (TransactionID)
        REFERENCES BonusTransaction (TransactionID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_LotDeduction_BonusLot FOREIGN KEY (LotID)
        REFERENCES BonusLot (LotID)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT FK_LotDeduction_Settlement FOREIGN KEY (SettlementID)
        REFERENCES Settlement (SettlementID)
        ON UPDATE CASCADE
        ON DELETE SET NULL,
    CONSTRAINT CHK_LotDeduction_Amount CHECK (DeductedAmount > 0)
);