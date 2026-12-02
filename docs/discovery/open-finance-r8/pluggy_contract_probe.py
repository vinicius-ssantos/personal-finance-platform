"""R8 discovery only: contract mapping from synthetic Pluggy-shaped fixtures."""
from decimal import Decimal
import json
import unittest

def money(value):
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, (Decimal, int)):
        raise ValueError("numeric JSON required")
    value = Decimal(value)
    if not value.is_finite():
        raise ValueError("nonfinite")
    return value

def currency(row):
    code = row.get("currencyCode")
    if code not in ("BRL", "USD"):
        raise ValueError("unsupported or missing currency")
    return code

def account(row):
    kind = row.get("type")
    if kind not in ("BANK", "CREDIT"):
        raise ValueError("unknown account type")
    if not row.get("id") or not row.get("itemId"):
        raise ValueError("missing source identity")
    bank = row.get("bankData") or {}
    return {"id":row["id"],"item":row["itemId"],"kind":kind,"currency":currency(row),
        "available":money(row.get("balance")) if kind=="BANK" else None,
        "card_reported":money(row.get("balance")) if kind=="CREDIT" else None,
        "accounting":money(bank.get("closingBalance")) if kind=="BANK" else None,
        "auto_invested":money(bank.get("automaticallyInvestedBalance")) if kind=="BANK" else None}

def investment(row):
    if not row.get("id") or not row.get("itemId"):
        raise ValueError("missing source identity")
    return {"id":row["id"],"item":row["itemId"],"currency":currency(row),
        "gross":money(row.get("amount")),"net":money(row.get("balance")),
        "quantity":money(row.get("quantity")),"price":money(row.get("value")),
        "valuation_date":row.get("date"),"contracted_rate":money(row.get("rate")),
        "rate_type":row.get("rateType"),"performance":money(row.get("annualRate")),
        "profit":money(row.get("amountProfit")),"withdrawal":money(row.get("amountWithdrawal"))}

def read_pages(pages, item, mapper):
    if not pages: raise ValueError("no pages")
    total, count = pages[0].get("total"), pages[0].get("totalPages")
    if type(total) is not int or total < 0 or type(count) is not int or count < 1 or count > 100 or len(pages)!=count:
        raise ValueError("unproven pagination")
    seen = set()
    records = []
    for i,p in enumerate(pages,1):
        if (p.get("page"),p.get("total"),p.get("totalPages"))!=(i,total,count):
            raise ValueError("inconsistent page metadata")
        if not isinstance(p.get("results"),list): raise ValueError("invalid results")
        for row in p["results"]:
            result=mapper(row)
            if result["item"]!=item or result["id"] in seen:
                raise ValueError("wrong item or repeated identity")
            seen.add(result["id"])
            records.append(result)
    if len(records)!=total: raise ValueError("count mismatch")
    return records

def classify_empty(*, expired, resources_collected, pending, available, product_ok):
    # Internal diagnostic labels, not provider status names. No authorization to publish zero.
    if expired: return "REVOKED_OR_EXPIRED"
    if not product_ok: return "COLLECTION_ERROR"
    if not resources_collected: return "UNKNOWN"
    if pending: return "PENDING_AUTHORIZATION"
    if available: return "EXPECTED_DATA_MISSING"
    return "NOT_SHARED"

def parse(raw):
    return json.loads(raw,parse_float=Decimal)

def inv(**changes):
    return {"id":"a","itemId":"synthetic","currencyCode":"BRL","amount":100,
        "balance":90,"quantity":Decimal("1.23456789"),"rate":110,"rateType":"CDI",**changes}
def page(rows, p=1,total=1,count=1):
    return {"page":p,"total":total,"totalPages":count,"results":rows}

class ContractTests(unittest.TestCase):
    def test_bank_no_double_count(self):
        a=account({"id":"a","itemId":"synthetic","type":"BANK","currencyCode":"BRL","balance":100,
            "bankData":{"closingBalance":120,"automaticallyInvestedBalance":100}})
        self.assertEqual((a["available"],a["accounting"],a["auto_invested"]),(100,120,100))
        self.assertNotIn("total",a)
    def test_card_not_asset(self):
        a=account({"id":"a","itemId":"synthetic","type":"CREDIT","currencyCode":"BRL","balance":-10})
        self.assertIsNone(a["available"])
        self.assertEqual(a["card_reported"],-10)
    def test_missing_vs_zero(self):
        self.assertIsNone(investment(inv(balance=None))["net"])
        self.assertEqual(investment(inv(balance=0))["net"],0)
    def test_gross_net_separate(self):
        a=investment(inv())
        self.assertEqual((a["gross"],a["net"]),(100,90))
    def test_contracted_not_performance(self):
        a=investment(inv())
        self.assertEqual(a["contracted_rate"],110)
        self.assertIsNone(a["performance"])
        self.assertIsNone(a["profit"])
    def test_decimal_from_wire(self):
        a=investment(parse('{"id":"a","itemId":"synthetic","currencyCode":"USD","amount":0.10,"balance":0.09,"quantity":0.123456789}'))
        self.assertEqual(a["quantity"],Decimal("0.123456789"))
        self.assertEqual(a["currency"],"USD")
    def test_invalid_amount(self):
        for v in (True,"100",Decimal("NaN"),Decimal("Infinity")):
            with self.subTest(v=v),self.assertRaises(ValueError): investment(inv(balance=v))
    def test_unknown_currency(self):
        with self.assertRaises(ValueError): investment(inv(currencyCode=None))
    def test_numbered_pages(self):
        a=read_pages([page([inv()],1,2,2),page([inv(id="b",currencyCode="USD")],2,2,2)],"synthetic",investment)
        self.assertEqual([v["currency"] for v in a],["BRL","USD"])
    def test_incomplete_pages(self):
        for pages in ([page([inv()],1,2,2)], [page([inv()],1,2,1)], [page([inv()],1,2,2),page([inv(id="b")],2,3,2)]):
            with self.subTest(pages=pages),self.assertRaises(ValueError):read_pages(pages,"synthetic",investment)
    def test_duplicate_or_wrong_item(self):
        for rows in ([inv(),inv()],[inv(itemId="other")]):
            with self.subTest(rows=rows),self.assertRaises(ValueError):read_pages([page(rows,total=len(rows))],"synthetic",investment)
    def test_empty_diagnostics(self):
        baseline=dict(expired=False,resources_collected=True,pending=False,available=False,product_ok=True)
        self.assertEqual(classify_empty(**baseline),"NOT_SHARED")
        for key,value,expected in [("expired",True,"REVOKED_OR_EXPIRED"),("resources_collected",False,"UNKNOWN"),("pending",True,"PENDING_AUTHORIZATION"),("available",True,"EXPECTED_DATA_MISSING"),("product_ok",False,"COLLECTION_ERROR")]:
            with self.subTest(key=key): self.assertEqual(classify_empty(**(baseline|{key:value})),expected)

if __name__=="__main__": unittest.main(verbosity=2)
