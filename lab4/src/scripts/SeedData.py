#!/usr/bin/env python3
import argparse
import csv
import os
import random
import subprocess
import sys
from calendar import monthrange
from collections import defaultdict
from contextlib import ExitStack
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from decimal import Decimal
from itertools import permutations

from pathlib import Path
from tempfile import TemporaryDirectory


DAY = timedelta(days=1)
SECOND = timedelta(seconds=1)
MINUTE = timedelta(minutes=1)
CREDIT, SPEND, EXPIRE, REVERSE = 'Начисление', 'Списание', 'Сгорание', 'Сторно'
POSTED, CANCELLED = 'Проведена', 'Отменена'
DRAFT, APPROVED, CLOSED = 'Черновик', 'Утвержден', 'Закрыт'
TIERS = (
    ('Базовый', 0, 100, 'Стандартное начисление'),
    ('Серебряный', 10_000, 125, 'Повышенное начисление'),
    ('Золотой', 50_000, 150, 'Максимальное начисление'),
)

TABLES = {
    'partner': 'partnerid partnername regnumber legaldetails contactinfo cooperationterms status',
    'partnercontract': 'contractid contractnumber partnerid signdate startdate enddate mainterms status',
    'loyaltyrule': 'ruleid rulecode tierid contractid rulename operationtype purchasecategories '
                   'applicationconditions percentagevalue limitrestriction startdate enddate',
    'member': 'memberid fullname email phone registrationdate currenttiername status',
    'card': 'cardid cardnumber memberid issuedate expirationdate',
    'bonusaccount': 'memberid openeddate currentbalance',
    'membertierhistory': 'memberid startdate tierid enddate previoustiervalue',
    'purchase': 'purchaseid externalid memberid partnerid cardid purchasedatetime amount status',
    'purchaseruleapplication': 'ruleapplicationid purchaseid ruleid calculatedbonus appliedat',
    'campaign': 'campaignid campaignname startdate enddate participationconditions rewardamount status',
    'campaignprogress': 'progressid memberid campaignid currentvalue targetvalue status updatedat',
    'campaignprogressevent': 'eventid purchaseid progressid externaleventcode eventdatetime contributionamount',
    'settlement': 'settlementid partneraid partnerbid periodstart periodend totalaccruedamount '
                  'totaldeductedamount totalnetamount status',
    'settlementpayment': 'paymentid payerpartnerid receiverpartnerid settlementid paymentdatetime '
                         'amount currency purpose currentstatus',
    'bonustransaction': 'transactionid memberid purchaseid partnerid progressid settlementid ruleapplicationid '
                        'operationdatetime operationtype bonusamount reason balanceafter',
    'bonuslot': 'lotid transactionid memberid initialamount remainingamount accrualdate expirationdate accrualbasis',
    'lotdeduction': 'deductionid transactionid lotid settlementid documentnumber '
                    'deductiondatetime deductedamount reason',
}
IDENTITY_KEYS = {
    table: columns.split()[0]
    for table, columns in TABLES.items()
    if table not in {'bonusaccount', 'membertierhistory'}
}
ID_TABLES = {key: table for table, key in IDENTITY_KEYS.items()}
ID_TABLES.update(dict.fromkeys(('partneraid', 'partnerbid', 'payerpartnerid', 'receiverpartnerid'), 'partner'))


class Rows:
    def __init__(self, directory, stack):
        self.counts = dict.fromkeys(IDENTITY_KEYS, 0)
        self.write_enabled = True
        self.writers = {}
        for table in TABLES:
            file = stack.enter_context((directory / f'{table}.csv').open('w', encoding='utf-8', newline=''))
            self.writers[table] = csv.writer(file)

    def reserve(self, table):
        self.counts[table] += 1
        return self.counts[table]

    def write(self, table, *values):
        if self.write_enabled:
            self.writers[table].writerow(values)

    def add(self, table, *values):
        number = self.reserve(table)
        self.write(table, number, *values)
        return number


def month(value, delta=0):
    year, number = divmod(value.year * 12 + value.month - 1 + delta, 12)
    return date(year, number + 1, 1)


def midnight(value):
    return datetime.combine(value, time.min)


def money(cents):
    return Decimal(cents).scaleb(-2)


def percent(cents, basis_points):
    return (cents * basis_points + 5000) // 10_000


@dataclass
class Lot:
    id: int
    transaction: int
    issuer: int | None
    opened: datetime
    expires: datetime
    initial: int
    remaining: int


class Ledger:
    def __init__(self, rows, member, registered):
        self.rows = rows
        self.member = member
        self.registered = registered
        self.operations = []
        self.lots = []

    def operation(self, at, kind, amount, reason, *, purchase=None, partner=None,
                  progress=None, settlement=None, rule=None):
        tx = self.rows.reserve('bonustransaction')
        self.operations.append((at, tx, kind, amount, reason, purchase, partner, progress, settlement, rule))
        return tx

    def credit(self, at, amount, reason, lifetime, *, purchase=None, partner=None, progress=None, rule=None):
        tx = self.operation(at, CREDIT, amount, reason, purchase=purchase, partner=partner,
                            progress=progress, rule=rule)
        lot = Lot(self.rows.reserve('bonuslot'), tx, partner, at, at + lifetime * DAY, amount, amount)
        self.lots.append(lot)
        return lot

    def debit(self, at, kind, reason, document, lots, *, lot_settlement=None, deduction_reason=None, **links):
        tx = self.operation(at, kind, -sum(amount for _, amount in lots), reason, **links)
        for lot, amount in lots:
            lot.remaining -= amount
            self.rows.add('lotdeduction', tx, lot.id, lot_settlement, document, at, money(amount),
                          deduction_reason or reason)

    def finish(self, snapshot):
        for lot in self.lots:
            if lot.expires < snapshot and lot.remaining:
                self.debit(lot.expires, EXPIRE, 'Истёк срок бонусного лота', f'PY86-EXP-{lot.id}',
                           [(lot, lot.remaining)], deduction_reason='Истечение срока действия бонусов')
            basis = 'Награда за кампанию' if lot.issuer is None else 'Покупка у партнёра'
            self.rows.write('bonuslot', lot.id, lot.transaction, self.member, money(lot.initial),
                            money(lot.remaining), lot.opened, lot.expires, basis)

        balance = 0
        for at, tx, kind, amount, reason, purchase, partner, progress, settlement, rule in sorted(self.operations):
            balance += amount
            self.rows.write('bonustransaction', tx, self.member, purchase, partner, progress, settlement, rule,
                            at, kind, money(amount), reason, money(balance))
        self.rows.write('bonusaccount', self.member, self.registered, money(balance))


@dataclass(frozen=True)
class Receipt:
    id: int
    code: str
    partner: int
    at: datetime
    amount: int
    cancelled: bool
    spend: bool = False


@dataclass(frozen=True)
class Campaign:
    id: int
    start: datetime
    end: datetime
    reward: int
    target: int
    partner: int | None = None
    by_amount: bool = False


def add_purchase(rows, code, member, partner, card, at, amount, cancelled, spend=False):
    number = rows.add('purchase', code, member, partner, card, at, money(amount),
                      CANCELLED if cancelled else POSTED)
    return Receipt(number, code, partner, at, amount, cancelled, spend)


def add_partner(rows, code, name, starts, terms, ends=None):
    partner = rows.add('partner', name, code, f'Учебная организация, рег. номер {code}',
                       f'{code.lower()}@python86.example.test', terms, 'Активен')
    contract = rows.add('partnercontract', code, partner, starts - 5 * DAY, starts, ends, terms, 'Действует')
    return partner, contract


def add_member(rows, code, name, registered, tier, status='Активен'):
    member = rows.add('member', name, f'{code.lower()}@python86.example.test',
                      f'+7886{rows.counts["member"] + 1:07d}', registered, TIERS[tier - 1][0], status)
    year = registered.year + 3
    expires = registered.replace(year=year, day=min(registered.day, monthrange(year, registered.month)[1]))
    card = rows.add('card', code, member, registered, expires)
    return member, card


def add_campaign(rows, name, start, end, conditions, reward, target, snapshot, partner=None, by_amount=False):
    status = 'Планируется' if start >= snapshot else 'Завершена' if end < snapshot else 'Активна'
    number = rows.add('campaign', name, start, end, conditions, money(reward), status)
    return Campaign(number, start, end, reward, target, partner, by_amount)


def record_progress(rows, member, registered, campaign, receipts, snapshot, event_delay, reward_allowed=True):
    progress = rows.reserve('campaignprogress')
    total = 0
    updated = max(midnight(registered), campaign.start)
    event_limit = min(campaign.end, snapshot)
    for receipt in receipts:
        event_at = receipt.at + event_delay
        if receipt.cancelled or receipt.at < campaign.start or event_at > event_limit:
            continue
        if campaign.partner is not None and receipt.partner != campaign.partner:
            continue
        contribution = money(receipt.amount) if campaign.by_amount else 1
        rows.add('campaignprogressevent', receipt.id, progress, f'{receipt.code}-C{campaign.id}',
                 event_at, contribution)
        total += contribution
        updated = max(updated, event_at)

    rewarded = total >= campaign.target and campaign.end < snapshot and reward_allowed
    status = 'Вознаграждено' if rewarded else 'Выполнено' if total >= campaign.target else 'В процессе'
    rows.write('campaignprogress', progress, member, campaign.id, total, campaign.target, status, updated)
    return progress, rewarded


DEMO_SHOPS = (
    ('Булочная «Тёплый хлеб»', 'Выпечка и напитки', 5, 280),
    ('Книжный «Переплёт»', 'Книги и канцтовары', 7, 650),
    ('Супермаркет «Листок»', 'Продукты', 3, 900),
    ('Спортмагазин «Маршрут»', 'Спорттовары', 6, 2500),
    ('Магазин «Дом и свет»', 'Товары для дома', 5, 1500),
    ('Театр «Малая сцена»', 'Билеты', 4, 1100),
    ('Цветочная «Вереск»', 'Цветы и подарки', 5, 800),
)

DEMO_MEMBERS = (
    ('Мария Кузнецова', 0, 4, 3, 160),
    ('Дмитрий Орлов', 0, 3, 4, 240),
    ('Елена Смирнова', 0, 2, 2, 120),
    ('Артём Волков', 0, 3, 1, 90),
    ('Анна Морозова', 0, 2, 5, 200),
    ('Кирилл Новиков', 1, 2, 6, 130),
    ('Ольга Соколова', 1, 3, 3, 110),
    ('Игорь Попов', 2, 1, 4, 140),
    ('Софья Лебедева', 2, 2, 2, 100),
    ('Павел Козлов', 3, 2, 5, 120),
    ('Ирина Белова', 3, 1, 6, 110),
    ('Максим Фёдоров', 4, 1, 7, 95),
    ('Вера Васильева', 5, 1, 1, 85),
    ('Алексей Егоров', 6, 0, 3, 100),
)


def demo_receipts(member_number, joining, visits, favorite, factor, partners, first, snapshot):
    receipts = []
    for period in range(joining, 8):
        for visit in range(1, visits + 1 - int((member_number + period) % 7 == 0)):
            visit_date = month(first, period) + (1 + (member_number * 3 + period * 7 + visit * 11) % 26) * DAY
            if visit_date >= snapshot.date():
                continue
            shop = favorite if visit == 1 else 1 + (member_number + 2 * visit + period) % 7
            variation = member_number * 101 + period * 43 + visit * 67
            at = datetime.combine(visit_date, time(9)) + ((variation * 13) % 660) * MINUTE
            base_check = DEMO_SHOPS[shop - 1][3]
            amount = (base_check + (variation * 17) % (2 * base_check)) * factor
            if variation % 9 == 0:
                amount = amount * 5 // 2
            amount = ((amount + 500) // 1000) * 1000
            receipts.append((at, f'PY86-CH-{member_number}-{period}-{visit}', partners[shop - 1],
                             amount, variation % 19 == 0, variation % 11 != 0, variation % 4 == 0))
    return sorted(receipts)


def tier_reviews(receipts, first_month, joining_month):
    reviews = []
    for offset in range(joining_month, 8):
        reviewed = midnight(month(first_month, offset))
        window_start = midnight(month(reviewed, -3))
        recent = sum(p[3] for p in receipts if not p[4] and window_start <= p[0] < reviewed)
        tier = max(i for i, (_, threshold, _, _) in enumerate(TIERS, 1) if recent >= threshold * 100)
        if not reviews or reviews[-1][1] != tier:
            reviews.append((reviewed, tier))
    return reviews


class Clearing:
    def __init__(self, rows, snapshot, partners):
        self.rows = rows
        self.snapshot = snapshot
        self.partners = partners
        self.statements = {}

    def record(self, lot, acceptor, at, amount):
        if lot.issuer is None or lot.issuer == acceptor or month(at) == month(self.snapshot):
            return None
        key = (lot.issuer, acceptor, month(at))
        if key not in self.statements:
            self.statements[key] = (self.rows.reserve('settlement'), {}, 0)
        number, lots, redeemed = self.statements[key]
        lots[lot.id] = lot.initial
        self.statements[key] = (number, lots, redeemed + amount)
        return number

    def finish(self):
        for (issuer, acceptor, start), (number, lots, redeemed) in self.statements.items():
            end = month(start, 1) - DAY
            status = DRAFT if end + 4 * DAY >= self.snapshot.date() else APPROVED
            if status == APPROVED:
                first = percent(redeemed, 7000) if (self.partners.index(issuer) + 1) % 3 == 0 else redeemed
                paid = 0
                for due, amount in ((end + 8 * DAY, first), (end + 45 * DAY, redeemed - first)):
                    if due < self.snapshot.date() and amount:
                        self.rows.add('settlementpayment', issuer, acceptor, number,
                                      datetime.combine(due, time(12)), money(amount), 'RUB',
                                      f'Компенсация бонусов за {start:%Y-%m}', 'Исполнен')
                        paid += amount
                if paid == redeemed:
                    status = CLOSED
            self.rows.write('settlement', number, issuer, acceptor, start, end,
                            money(sum(lots.values())), money(redeemed), money(redeemed), status)


def demo_purchase_operations(rows, ledger, receipt, clearing, rules, tier):
    spend = 0
    if receipt.spend and not receipt.cancelled:
        available = [lot for lot in ledger.lots if lot.opened <= receipt.at < lot.expires and lot.remaining]
        spend = min(sum(lot.remaining for lot in available), percent(receipt.amount, 3000), 150_000)
        if spend:
            rule, _ = rules[receipt.partner, tier, SPEND]
            application = rows.add('purchaseruleapplication', receipt.id, rule, money(spend), receipt.at)
            allocations = defaultdict(list)
            remaining = spend
            for lot in available:
                amount = min(lot.remaining, remaining)
                settlement = clearing.record(lot, receipt.partner, receipt.at, amount)
                allocations[settlement].append((lot, amount))
                remaining -= amount
                if not remaining:
                    break
            for settlement, lots in allocations.items():
                ledger.debit(receipt.at, SPEND, 'Оплата части покупки бонусами', f'{receipt.code}-SP', lots,
                             lot_settlement=settlement, deduction_reason='Оплата покупки',
                             purchase=receipt.id, partner=receipt.partner, rule=application)

    rule, rate = rules[receipt.partner, tier, CREDIT]
    earned = min(percent(receipt.amount - spend, rate), 200_000)
    application = rows.add('purchaseruleapplication', receipt.id, rule, money(earned), receipt.at)
    lot = ledger.credit(receipt.at + SECOND, earned, 'Начисление по чеку', 120,
                        purchase=receipt.id, partner=receipt.partner, rule=application)
    if receipt.cancelled:
        ledger.debit(receipt.at + MINUTE, REVERSE, 'Отмена покупки', f'{receipt.code}-REV', [(lot, earned)],
                     deduction_reason='Отмена начисления по чеку', purchase=receipt.id,
                     partner=receipt.partner, rule=application)


def generate_demo(rows, snapshot):
    first = month(snapshot, -7)
    partners, rules = [], {}
    for number, (name, category, accrual, _) in enumerate(DEMO_SHOPS, 1):
        partner, contract = add_partner(rows, f'PY86-SH-{number}', name, first,
                                        'Начисление по уровню участника. Оплата бонусами до 30% чека.')
        partners.append(partner)
        for tier, (_, _, multiplier, _) in enumerate(TIERS, 1):
            for kind, suffix, title, rate, limit in (
                (CREDIT, 'earn', 'Начисление на денежную часть покупки', accrual * multiplier, 2000),
                (SPEND, 'spend', 'Оплата до 30% чека в пределах доступного остатка', 3000, 1500),
            ):
                rule = rows.add('loyaltyrule', f'PY86-{number}-{tier}-{suffix}', tier, contract,
                                title, kind, category, title, money(rate), limit,
                                first, first.replace(year=first.year + 5))
                rules[partner, tier, kind] = rule, rate

    campaigns = []
    for name, condition, reward, target, offset, duration, partner, by_amount in (
        ('Покупки рядом', 'Четыре покупки у партнёров программы', 120, 4, 0, 2, None, False),
        ('Уютный дом', 'Покупки в «Дом и свет» на сумму от 5 000 рублей', 350, 5000, 3, 3, partners[4], True),
        ('Билеты на вечер', 'Две покупки билетов в «Малой сцене»', 200, 2, 6, 2, partners[5], False),
        ('Цветы к празднику', 'Две покупки в «Вереске»', 160, 2, 8, 1, partners[6], False),
    ):
        campaigns.append(add_campaign(rows, f'{name} (Python)', midnight(month(first, offset)),
                                      midnight(month(first, offset + duration)) - SECOND,
                                      condition, reward * 100, target, snapshot, partner, by_amount))

    clearing = Clearing(rows, snapshot, partners)
    for number, (name, joining, visits, favorite, factor) in enumerate(DEMO_MEMBERS, 1):
        registered = month(first, joining)
        planned = demo_receipts(number, joining, visits, favorite, factor, partners, first, snapshot)
        reviews = tier_reviews(planned, first, joining)
        member, card = add_member(rows, f'PY86-M-{number}', name, registered, reviews[-1][1])
        for i, (reviewed, tier) in enumerate(reviews):
            end = reviews[i + 1][0] if i + 1 < len(reviews) else None
            previous = TIERS[reviews[i - 1][1] - 1][0] if i else None
            rows.write('membertierhistory', member, reviewed, tier, end, previous)

        receipts = [add_purchase(rows, code, member, shop, card if used_card else None, at, amount, cancelled, spend)
                    for at, code, shop, amount, cancelled, used_card, spend in planned]
        ledger = Ledger(rows, member, registered)
        rewards = []
        for i, campaign in enumerate(campaigns, 1):
            if campaign.start >= snapshot or campaign.end < midnight(registered) or (number + i) % 4 == 0:
                continue
            progress, rewarded = record_progress(rows, member, registered, campaign, receipts, snapshot, MINUTE)
            if rewarded:
                rewards.append((min(snapshot, campaign.end + 2 * SECOND), progress, campaign.reward))

        for receipt in receipts:
            while rewards and rewards[0][0] <= receipt.at:
                at, progress, amount = rewards.pop(0)
                ledger.credit(at, amount, 'Награда за кампанию', 90, progress=progress)
            tier = next(tier for reviewed, tier in reversed(reviews) if reviewed <= receipt.at)
            demo_purchase_operations(rows, ledger, receipt, clearing, rules, tier)

        for at, progress, amount in rewards:
            ledger.credit(at, amount, 'Награда за кампанию', 90, progress=progress)
        ledger.finish(snapshot)
    clearing.finish()


def load_settlements(rows, partners, snapshot):
    settlements = {}
    for pair_number, (issuer, acceptor) in enumerate(permutations(partners[:8], 2), 1):
        for age in range(1, 19):
            start, end = month(snapshot, -age), month(snapshot, 1 - age) - DAY
            accrued = 10_000 + pair_number * 250 + age * 100
            deducted = 6_000 + pair_number * 150 + age * 50
            if (pair_number + age) % 13 == 0:
                accrued, deducted = deducted, accrued
            net = accrued - deducted
            if age == 1 or (pair_number + age) % 4 == 0:
                status = DRAFT
            elif age > 12:
                status = CLOSED
            else:
                status = APPROVED
            number = rows.add('settlement', issuer, acceptor, start, end, accrued, deducted, net, status)
            if status != DRAFT:
                settlements[issuer, acceptor, start] = number
            payer, receiver = (issuer, acceptor) if net > 0 else (acceptor, issuer)
            shares = (30, 30, 40, 20, 20, 20) if status == CLOSED else (20,) * 6
            for i, share in enumerate(shares, 1):
                at = min(midnight(end) + i * 3 * DAY, snapshot - MINUTE)
                payment_status = 'Исполнен' if i <= 3 else 'В обработке' if i in (4, 6) else 'Отклонен'
                rows.add('settlementpayment', payer, receiver, number, at, money(abs(net) * share),
                         'USD' if i == 5 else 'RUB', f'Транш {i} по расчёту PY86-{number}', payment_status)
    return settlements


def generate_load(rows, snapshot, group, rng):
    partners = [
        add_partner(rows, f'PY86-LS-{group}-{i}', f'Партнёр Python №{group}.{i}',
                    snapshot.date() - 700 * DAY, 'Начисление 5%, ежемесячный клиринг',
                    snapshot.date() + 365 * DAY)[0]
        for i in range(1, 18)
    ]
    settlements = load_settlements(rows, partners, snapshot)
    enrolled = defaultdict(list)
    for i in range(20):
        start = snapshot + (i * 20 - 431) * DAY
        campaign = add_campaign(rows, f'Маркетинговая кампания Python №{group}.{i + 1}',
                                start, start + 150 * DAY, 'Серия покупок у партнёров программы',
                                (200 + (i % 5) * 100) * 100, 2 + i % 4, snapshot)
        for participant in rng.sample(range(5000), 500):
            enrolled[participant].append(campaign)

    for i in range(5000):
        code = f'PY86-LM-{group}-{i + 1}'
        registered = snapshot.date() + (i % 130 - 700) * DAY
        tier = 3 if i % 10 == 0 else 2 if i % 3 == 0 else 1
        status = 'Заблокирован' if i % 25 == 0 else 'Активен'
        member, card = add_member(rows, code, f'Участник Python №{group}.{i + 1}', registered, tier, status)
        rows.write('membertierhistory', member, registered, tier, None, None)
        ledger = Ledger(rows, member, registered)
        receipts = []
        completed = 0

        for visit in range(30):
            at = snapshot + (-540 + visit * 17 + rng.randrange(9)) * DAY + rng.randrange(86400) * SECOND
            partner = rng.choice(partners)
            cancelled = (i + visit) % 15 == 0
            used_card = card if (i + visit) % 11 else None
            receipt = add_purchase(rows, f'{code}-CH-{visit + 1}', member, partner, used_card, at,
                                   rng.randrange(200, 5000) * 100, cancelled)
            receipts.append(receipt)
            if cancelled:
                continue

            accrued = max(percent(receipt.amount, 500), 1000)
            lot = ledger.credit(at + 5 * SECOND, accrued, 'Начисление за нагрузочную покупку', 180,
                                purchase=receipt.id, partner=partner)
            completed += 1
            if completed > 25:
                continue

            at = lot.opened + 10 * DAY
            spender = partner
            if (i + visit) % 3 == 0 and partner in partners[:8]:
                spender = partners[(partners.index(partner) + 1 + rng.randrange(7)) % 8]
            settlement = settlements.get((partner, spender, month(at)))
            with_purchase = (i + 2 * visit) % 5 != 0
            spent = percent(accrued, 4000)
            ledger.debit(at, SPEND, 'Оплата бонусами', f'{receipt.code}-SP', [(lot, spent)],
                         lot_settlement=settlement if with_purchase else None, partner=spender,
                         purchase=receipt.id if with_purchase else None,
                         settlement=None if with_purchase else settlement)

        for campaign in enrolled[i]:
            progress, rewarded = record_progress(rows, member, registered, campaign, receipts, snapshot,
                                                 10 * SECOND, reward_allowed=(i + campaign.id) % 2 == 0)
            if rewarded:
                ledger.credit(campaign.end + SECOND, campaign.reward, 'Награда за кампанию', 90, progress=progress)
        ledger.finish(snapshot)


def sql_string(value):
    return "'" + value.replace("'", "''") + "'"


def build_load_script(counts, tiers, markers):
    tables = ', '.join(f'public.{table}' for table in ('tier', *TABLES))
    marker_list = ', '.join(map(sql_string, markers))
    yield f"""BEGIN;
SET LOCAL search_path = pg_catalog, public;
LOCK TABLE {tables} IN SHARE ROW EXCLUSIVE MODE;

DO $guard$
BEGIN
    IF EXISTS (SELECT FROM public.member WHERE email IN ({marker_list})) THEN
        RAISE EXCEPTION 'Данные Python уже загружены в эту базу';
    END IF;
END
$guard$;
"""
    for i, (name, threshold, rate, privileges) in enumerate(tiers, 1):
        yield f"""INSERT INTO public.tier (tiername, thresholdvalue, accrualrate, privileges)
VALUES ({sql_string(name)}, {threshold}, {rate / 100:.2f}, {sql_string(privileges)})
ON CONFLICT (tiername) DO NOTHING;
SELECT tierid AS tier_{i} FROM public.tier WHERE tiername = {sql_string(name)}
\\gset"""
    for table, key in IDENTITY_KEYS.items():
        sequence = f"pg_get_serial_sequence('public.{table}', '{key}')"
        yield f"""SELECT greatest(coalesce(max({key}), 0), coalesce(pg_sequence_last_value({sequence}::regclass), 0))
    AS offset_{table} FROM public.{table}
\\gset
SELECT format('ALTER SEQUENCE %s RESTART WITH %s', {sequence}, :offset_{table} + {counts[table]} + 1)
\\gexec"""

    remap = {field: f'{field} + :offset_{table}' for field, table in ID_TABLES.items()}
    remap['tierid'] = 'CASE tierid WHEN 1 THEN :tier_1 WHEN 2 THEN :tier_2 ELSE :tier_3 END'
    overrides = {
        'bonuslot': {'remainingamount': """CASE WHEN EXISTS (
    SELECT FROM pg_trigger WHERE tgrelid = 'public.lotdeduction'::regclass
      AND tgname = 'trg_20_lot_deduction' AND tgenabled IN ('O', 'A')
) THEN initialamount ELSE remainingamount END"""},
        'settlement': {'status': "'Черновик'"},
    }
    for table, columns in TABLES.items():
        fields = columns.split()
        columns = ', '.join(fields)
        stage = f'py86_{table}'
        expressions = remap | overrides.get(table, {})
        values = ', '.join(expressions.get(field, field) for field in fields)
        override = ' OVERRIDING SYSTEM VALUE' if table in IDENTITY_KEYS else ''
        yield f"""CREATE TEMP TABLE {stage} AS SELECT {columns} FROM public.{table} WITH NO DATA;
\\copy {stage} FROM '{table}.csv' WITH (FORMAT csv)
INSERT INTO public.{table} ({columns}){override}
SELECT {values} FROM {stage};"""
        if table != 'settlement':
            yield f'DROP TABLE {stage};'

    yield f"""
UPDATE public.settlement AS s
SET status = staged.status
FROM py86_settlement AS staged
WHERE s.settlementid = staged.settlementid + :offset_settlement AND s.status <> staged.status;
DROP TABLE py86_settlement;
COMMIT;
VACUUM (ANALYZE) {tables};
"""


def ensure_schema(psql, env):
    tables = set(TABLES) | {'tier'}
    names = ', '.join(map(sql_string, sorted(tables)))
    existing = set(subprocess.check_output(
        [*psql, '-Atc', f"SELECT tablename FROM pg_catalog.pg_tables WHERE schemaname = 'public' AND tablename IN ({names})"],
        env=env, encoding='utf-8',
    ).splitlines())
    if existing == tables:
        return True
    if existing:
        missing = ', '.join(sorted(tables - existing))
        print(f'В схеме public не хватает таблиц: {missing}', file=sys.stderr)
        return False

    directory = Path(__file__).resolve().parent
    reset = 'DROP SCHEMA public CASCADE;\nCREATE SCHEMA public;'
    ddl = (directory / 'CreateTable.sql').read_text(encoding='utf-8')
    if not ddl.startswith(reset):
        print('Не удалось выделить команды создания таблиц из CreateTable.sql.', file=sys.stderr)
        return False
    setup = 'SET LOCAL client_min_messages = warning; CREATE SCHEMA IF NOT EXISTS public; SET LOCAL search_path = public;'
    subprocess.run(
        [*psql, '--single-transaction', '-c', setup, '-f', '-', '-f', str(directory / 'SeedData.sql')],
        input=ddl.removeprefix(reset), encoding='utf-8', env=env, check=True,
    )
    return True


def main():
    parser = argparse.ArgumentParser(description='Генерирует тестовые данные для PostgreSQL.')
    parser.add_argument('--dbname', help='имя базы PostgreSQL (или PGDATABASE)')
    parser.add_argument('--scale', type=int, default=3,
                        help='число блоков нагрузки по 150 000 покупок (по умолчанию 3)')
    parser.add_argument('--seed', type=int, default=42, help='начальное значение генератора (по умолчанию 42)')
    parser.add_argument('--as-of', type=date.fromisoformat, metavar='ГГГГ-ММ-ДД',
                        help='дата среза (по умолчанию текущая дата PostgreSQL)')
    parser.add_argument('--fill-missing', action='store_true',
                        help='создать таблицы при первом запуске и добавить отсутствующие блоки данных')
    args = parser.parse_args()
    if args.scale < 1:
        parser.error('--scale должен быть целым числом от 1')

    psql = ['psql', '-Xwq', '--set=ON_ERROR_STOP=1']
    if args.dbname:
        psql.extend(['--dbname', args.dbname])
    env = dict(os.environ, PGCLIENTENCODING='UTF8')
    markers = ['py86-m-1@python86.example.test']
    markers.extend(f'py86-lm-{group}-1@python86.example.test' for group in range(1, args.scale + 1))
    marker_list = ', '.join(map(sql_string, markers))
    try:
        if args.fill_missing and not ensure_schema(psql, env):
            return 1
        db_date, already_loaded = subprocess.check_output(
            [*psql, '-Atc', f"""
SELECT to_char(CURRENT_DATE, 'YYYY-MM-DD'), coalesce(string_agg(email, ','), '')
FROM public.member WHERE email IN ({marker_list})
"""],
            env=env, encoding='utf-8',
        ).strip().split('|')
        if already_loaded and not args.fill_missing:
            print('Данные Python уже загружены в эту базу.', file=sys.stderr)
            return 1
        loaded = set(already_loaded.split(','))
        missing = [marker for marker in markers if marker not in loaded]
        if not missing:
            print('Готово')
            return 0

        snapshot = midnight(args.as_of or date.fromisoformat(db_date))
        rng = random.Random(args.seed)
        last_group = markers.index(missing[-1])
        with TemporaryDirectory(prefix='loyalty-seed-') as name:
            with ExitStack() as stack:
                rows = Rows(Path(name), stack)
                rows.write_enabled = markers[0] not in loaded
                generate_demo(rows, snapshot)
                for group in range(1, last_group + 1):
                    rows.write_enabled = markers[group] not in loaded
                    generate_load(rows, snapshot, group, rng)
            script = '\n'.join(build_load_script(rows.counts, TIERS, missing))
            subprocess.run([*psql, '-f', '-'], input=script, encoding='utf-8', cwd=name, env=env, check=True)
    except FileNotFoundError as error:
        print(f'Не удалось запустить генератор. {error}', file=sys.stderr)
        return 1
    except subprocess.CalledProcessError:
        return 1

    print('Готово')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
