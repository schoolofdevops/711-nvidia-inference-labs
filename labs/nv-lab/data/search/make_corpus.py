#!/usr/bin/env python3
"""Write the synthetic policy corpus the search pipeline looks up: 120 short passages of a made-up parcel carrier's
support policies, 12 topics with 10 passages each. Nothing here comes from a real company or a third-party data set.
The passages are built from phrase tables with a fixed seed, so a second run writes the same bytes.

usage: python3 make_corpus.py [--out corpus.jsonl] [--seed 711]
"""
import argparse
import json
import random

# topic -> (title stem, sentence stems; {days}, {fee}, {doc}, {limit}, {place} are filled from the tables below)
TOPICS = {
    "delayed-parcel": ("Delayed parcels", [
        "If your parcel has not arrived within {days} business days of the promised date, open a delay claim from the tracking page.",
        "A parcel counts as delayed when the tracking page shows no movement for {days} business days.",
        "For a delayed parcel the carrier refunds the shipping fee of {fee} when the delay passes {days} business days.",
        "Delay claims need the tracking number and the order date; we answer within {days} business days.",
    ]),
    "address-change": ("Changing the delivery address", [
        "You can change the delivery address of an order until it is handed to the local depot, using the tracking page.",
        "Once a parcel is out for delivery the address cannot be changed; ask for a redirect to a pickup {place} instead.",
        "An address change after dispatch costs {fee} and needs a {doc} that shows the new address.",
        "To correct a street number or a postcode, contact support with the order number before the parcel reaches the depot.",
    ]),
    "refund-damaged": ("Refunds for damaged items", [
        "If an item arrives damaged, send photos of the item and the box within {days} days of delivery to start a refund.",
        "Damaged items are refunded in full, including the shipping fee, once we have checked the photos.",
        "A refund for damage needs the {doc}; we pay it to the original payment method within {days} business days.",
        "Fragile items packed by the sender are covered up to {limit} per parcel unless the box was reused.",
    ]),
    "lost-parcel": ("Lost parcels", [
        "A parcel is declared lost when it has had no scan for {days} business days; we then start a trace.",
        "For a lost parcel we pay the declared value up to {limit}, after the trace has closed without a result.",
        "Lost parcel claims need the {doc} and the sender's name; the trace takes up to {days} business days.",
        "If a lost parcel turns up after a claim was paid, it is returned to the sender at no charge.",
    ]),
    "wrong-door": ("Parcel left at the wrong place", [
        "If the courier left the parcel at the wrong door, report it on the tracking page and we ask the courier for a photo.",
        "A parcel delivered to the wrong {place} is collected or replaced; tell us within {days} days of the scan.",
        "Misdelivered parcels are replaced at no charge when the delivery photo shows a different address.",
        "Report a wrong delivery with the tracking number; do not open the parcel if it carries another name.",
    ]),
    "pickup-point": ("Pickup points and lockers", [
        "Parcels sent to a pickup {place} are held for {days} days; after that they return to the sender.",
        "To collect a parcel from a locker, scan the code in the delivery message and carry a {doc}.",
        "You can move a parcel to another pickup {place} before it is out for delivery, for a fee of {fee}.",
        "A locker parcel that does not fit the locker is sent to the nearest staffed pickup {place}.",
    ]),
    "customs": ("Customs and duties", [
        "International parcels may carry import duties; the fee shown at checkout is an estimate of {fee}.",
        "A parcel held at customs needs a {doc} before it is released; this adds up to {days} business days.",
        "Duties are paid by the recipient unless the sender chose delivery duty paid at the time of booking.",
        "Parcels with food, batteries or liquids need extra documents; see the restricted goods list before sending.",
    ]),
    "return-item": ("Returning an item", [
        "To return an item, print the return label from your account within {days} days of delivery.",
        "A return is accepted when the item is unused and packed in its original box; we confirm by message.",
        "Return shipping is free when the item is faulty and costs {fee} when you simply change your mind.",
        "Refunds for returned items are paid {days} business days after the parcel reaches the sender.",
    ]),
    "signature": ("Signature and age checks", [
        "Parcels marked signature required are handed over only to an adult who signs on the courier's device.",
        "If nobody can sign, the courier leaves a card and the parcel goes to a pickup {place} after {days} days.",
        "Age-restricted parcels need a {doc} at the door; the courier will not leave them with a neighbour.",
        "You can ask for a different recipient to sign by naming them on the tracking page before delivery.",
    ]),
    "business-hours": ("Delivery windows and hours", [
        "Standard delivery runs between 8:00 and 18:00 on business days; the tracking page narrows it to a two-hour window.",
        "Saturday delivery is available in selected cities for an extra fee of {fee}.",
        "If you miss the window, the courier tries again the next business day and then holds the parcel for {days} days.",
        "Delivery windows can be changed on the tracking page until the morning of the delivery.",
    ]),
    "insurance": ("Insurance and declared value", [
        "Every parcel is insured up to {limit}; declare a higher value when booking to raise the cover.",
        "Extra insurance costs a small percentage of the declared value and is shown before you pay.",
        "To claim insurance you need the {doc}, the invoice for the goods and photos of the damage.",
        "Insurance pays the lower of the declared value and the repair or replacement cost, within {days} business days.",
    ]),
    "contact": ("Contacting support", [
        "Chat support answers within minutes on business days; the phone line is open from 8:00 to 20:00.",
        "Have the tracking number ready; support cannot see a parcel without it.",
        "For a complaint, write to the customer care team; you receive a reference number and an answer within {days} business days.",
        "Support can send the proof of delivery as a {doc} on request.",
    ]),
}
DAYS = ["2", "3", "5", "7", "10", "14", "21"]
FEES = ["4.50", "6.00", "8.90", "12.00", "15.00"]
DOCS = ["proof of purchase", "delivery receipt", "photo ID", "customs invoice", "claim form", "tracking confirmation"]
LIMITS = ["100", "250", "500", "1000"]
PLACES = ["point", "locker", "shop", "depot"]
PER_TOPIC = 10


def build(seed):
    rng = random.Random(seed)
    rows = []
    for key in sorted(TOPICS):
        title, stems = TOPICS[key]
        for i in range(PER_TOPIC):
            # two stems per passage, in a seeded order, each filled from the tables
            picks = rng.sample(stems, 2)
            fill = dict(days=rng.choice(DAYS), fee=rng.choice(FEES), doc=rng.choice(DOCS),
                        limit=rng.choice(LIMITS), place=rng.choice(PLACES))
            text = " ".join(s.format(**fill) for s in picks)
            rows.append({"id": len(rows), "topic": key, "title": "%s, section %d" % (title, i + 1), "text": text})
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="corpus.jsonl")
    ap.add_argument("--seed", type=int, default=711)
    a = ap.parse_args()
    rows = build(a.seed)
    with open(a.out, "w") as fh:
        for r in rows:
            fh.write(json.dumps(r, sort_keys=True) + "\n")
    print("wrote %d passages to %s" % (len(rows), a.out))


if __name__ == "__main__":
    main()
