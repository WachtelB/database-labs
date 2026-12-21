-- Триггер 1. Проверка списания бонусного лота и обновление его остатка
CREATE OR REPLACE FUNCTION trg_check_lot_deduction()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_lot BonusLot%ROWTYPE;
    v_tx BonusTransaction%ROWTYPE;
    v_available NUMERIC;
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE BonusLot
        SET RemainingAmount = RemainingAmount + OLD.DeductedAmount
        WHERE LotID = OLD.LotID;
        RETURN OLD;
    END IF;

    IF TG_OP = 'UPDATE'
       AND OLD.LotID IS NOT DISTINCT FROM NEW.LotID
       AND OLD.TransactionID IS NOT DISTINCT FROM NEW.TransactionID
       AND OLD.DeductionDateTime IS NOT DISTINCT FROM NEW.DeductionDateTime
       AND OLD.DeductedAmount IS NOT DISTINCT FROM NEW.DeductedAmount THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' AND OLD.LotID <> NEW.LotID THEN
        PERFORM 1
        FROM BonusLot
        WHERE LotID IN (OLD.LotID, NEW.LotID)
        ORDER BY LotID
        FOR UPDATE;
    ELSE
        PERFORM 1
        FROM BonusLot
        WHERE LotID = NEW.LotID
        FOR UPDATE;
    END IF;

    SELECT *
    INTO v_lot
    FROM BonusLot
    WHERE LotID = NEW.LotID;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Лот №% не найден. Доступно: 0 бонусов', NEW.LotID;
    END IF;

    v_available := v_lot.RemainingAmount;
    IF TG_OP = 'UPDATE' AND OLD.LotID = NEW.LotID THEN
        v_available := v_available + OLD.DeductedAmount;
    END IF;

    SELECT *
    INTO v_tx
    FROM BonusTransaction
    WHERE TransactionID = NEW.TransactionID;

    IF NOT FOUND OR v_lot.MemberID <> v_tx.MemberID THEN
        RAISE EXCEPTION 'Лот №% не относится к счёту операции №%. Доступно: % бонусов',
            NEW.LotID, NEW.TransactionID, v_available;
    END IF;

    IF NEW.DeductedAmount IS NULL OR NEW.DeductedAmount <= 0 THEN
        RAISE EXCEPTION 'Лот №%: списываемое количество должно быть положительным. Доступно: % бонусов',
            NEW.LotID, v_available;
    END IF;

    IF v_tx.BonusAmount >= 0 OR v_tx.OperationType = 'Начисление' THEN
        RAISE EXCEPTION 'Лот №%: операция №% не уменьшает баланс. Доступно: % бонусов',
            NEW.LotID, NEW.TransactionID, v_available;
    END IF;

    IF NEW.DeductionDateTime < v_lot.AccrualDate OR v_tx.OperationDateTime < v_lot.AccrualDate THEN
        RAISE EXCEPTION 'Лот №% ещё не начислен на дату списания. Доступно: 0 бонусов', NEW.LotID;
    END IF;

    IF v_tx.OperationType = 'Списание'
       AND (NEW.DeductionDateTime >= v_lot.ExpirationDate OR v_tx.OperationDateTime >= v_lot.ExpirationDate) THEN
        RAISE EXCEPTION 'Срок действия лота №% истёк. Доступно: 0 бонусов', NEW.LotID;
    END IF;

    IF NEW.DeductedAmount > v_available THEN
        RAISE EXCEPTION 'Недостаточно бонусов в лоте №%. Доступно: %, запрошено: %',
            NEW.LotID, v_available, NEW.DeductedAmount;
    END IF;

    IF TG_OP = 'UPDATE' AND OLD.LotID <> NEW.LotID THEN
        UPDATE BonusLot
        SET RemainingAmount = RemainingAmount + OLD.DeductedAmount
        WHERE LotID = OLD.LotID;

        UPDATE BonusLot
        SET RemainingAmount = RemainingAmount - NEW.DeductedAmount
        WHERE LotID = NEW.LotID;
    ELSIF TG_OP = 'UPDATE' THEN
        UPDATE BonusLot
        SET RemainingAmount = RemainingAmount + OLD.DeductedAmount - NEW.DeductedAmount
        WHERE LotID = NEW.LotID;
    ELSE
        UPDATE BonusLot
        SET RemainingAmount = RemainingAmount - NEW.DeductedAmount
        WHERE LotID = NEW.LotID;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_20_lot_deduction ON LotDeduction;
CREATE TRIGGER trg_20_lot_deduction
BEFORE INSERT OR UPDATE OF LotID, TransactionID, DeductionDateTime, DeductedAmount OR DELETE
ON LotDeduction
FOR EACH ROW
EXECUTE FUNCTION trg_check_lot_deduction();

-- Триггер 2. Защита утверждённого расчёта, состава его операций и контроль дублирования за период
CREATE OR REPLACE FUNCTION trg_forbid_change_approved_settlement()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.Status IN ('Утвержден', 'Закрыт') THEN
        RAISE EXCEPTION 'Расчёт №% зафиксирован в статусе «%»', OLD.SettlementID, OLD.Status;
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION trg_check_settlement_overlap()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_conflict_id BIGINT;
BEGIN
    IF NEW.Status IN ('Утвержден', 'Закрыт') THEN
        WITH all_links AS (
            SELECT TransactionID, SettlementID
            FROM BonusTransaction
            WHERE SettlementID IS NOT NULL
            UNION
            SELECT TransactionID, SettlementID
            FROM LotDeduction
            WHERE SettlementID IS NOT NULL
        )
        SELECT s.SettlementID
        INTO v_conflict_id
        FROM all_links cur
        JOIN all_links other ON other.TransactionID = cur.TransactionID
        JOIN Settlement s ON s.SettlementID = other.SettlementID
        WHERE cur.SettlementID = NEW.SettlementID
          AND s.SettlementID <> NEW.SettlementID
          AND s.Status IN ('Утвержден', 'Закрыт')
          AND s.PeriodStart <= NEW.PeriodEnd
          AND s.PeriodEnd >= NEW.PeriodStart
        ORDER BY s.SettlementID
        LIMIT 1;

        IF v_conflict_id IS NOT NULL THEN
            RAISE EXCEPTION 'Нельзя утвердить расчёт №%: операция уже включена в расчёт №% за пересекающийся период',
                NEW.SettlementID, v_conflict_id;
        END IF;
    END IF;

    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION trg_forbid_change_settlement_ops()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_old_settlement_id BIGINT;
    v_new_settlement_id BIGINT;
    v_old_tx_id BIGINT;
    v_new_tx_id BIGINT;
    v_conflict_id BIGINT;
BEGIN
    IF TG_OP = 'INSERT' AND TG_TABLE_NAME = 'bonustransaction' AND NEW.SettlementID IS NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP <> 'INSERT' THEN
        v_old_settlement_id := OLD.SettlementID;
        v_old_tx_id := OLD.TransactionID;
    END IF;

    IF TG_OP <> 'DELETE' THEN
        v_new_settlement_id := NEW.SettlementID;
        v_new_tx_id := NEW.TransactionID;
    END IF;

    SELECT s.SettlementID
    INTO v_conflict_id
    FROM Settlement s
    WHERE s.Status IN ('Утвержден', 'Закрыт')
      AND (
          s.SettlementID IN (v_old_settlement_id, v_new_settlement_id)
          OR (TG_TABLE_NAME = 'lotdeduction' AND EXISTS (
              SELECT 1
              FROM BonusTransaction b
              WHERE b.SettlementID = s.SettlementID
                AND b.TransactionID IN (v_old_tx_id, v_new_tx_id)
          ))
          OR (TG_TABLE_NAME = 'bonustransaction' AND EXISTS (
              SELECT 1
              FROM LotDeduction d
              WHERE d.SettlementID = s.SettlementID
                AND d.TransactionID IN (v_old_tx_id, v_new_tx_id)
          ))
      )
    ORDER BY s.SettlementID
    LIMIT 1;

    IF v_conflict_id IS NOT NULL THEN
        RAISE EXCEPTION 'Нельзя изменить состав операций расчёта №%', v_conflict_id;
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_settlement_status ON Settlement;
CREATE TRIGGER trg_settlement_status
BEFORE UPDATE OR DELETE
ON Settlement
FOR EACH ROW
EXECUTE FUNCTION trg_forbid_change_approved_settlement();

DROP TRIGGER IF EXISTS trg_settlement_overlap ON Settlement;
CREATE TRIGGER trg_settlement_overlap
AFTER UPDATE OF Status, PeriodStart, PeriodEnd
ON Settlement
FOR EACH ROW
EXECUTE FUNCTION trg_check_settlement_overlap();

DROP TRIGGER IF EXISTS trg_10_settlement_links ON BonusTransaction;
CREATE TRIGGER trg_10_settlement_links
BEFORE INSERT OR UPDATE OR DELETE
ON BonusTransaction
FOR EACH ROW
EXECUTE FUNCTION trg_forbid_change_settlement_ops();

DROP TRIGGER IF EXISTS trg_10_settlement_links ON LotDeduction;
CREATE TRIGGER trg_10_settlement_links
BEFORE INSERT OR UPDATE OR DELETE
ON LotDeduction
FOR EACH ROW
EXECUTE FUNCTION trg_forbid_change_settlement_ops();
