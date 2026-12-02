# Where this is going: a computer that can show what happened on it

vm-bake is one building block of a larger model. This page describes the
model: the idea, the chain of trust, what stands today and what does not.
It is written for a reader who wants to judge the idea, not to install a
product.

## 1 What this is, and what it is not

This is a **prototype**: a model and an object of study, built so that an
idea can be examined, judged and improved. It is not a product, and it is
a good way from production use by anybody but its author.

**The focus today is the logical and conceptual level.** The work goes
into making the model sound: every statement it makes about a computer
has to follow from something that was checked. Four properties are the
measure, and nothing else is:

- **Correctness:** the system does what its description says, and tests
  show it.
- **Integrity:** a change to the boot path, to a guest or to the owner's
  data does not go unnoticed.
- **Privacy:** a program sees the data it needs and no more.
- **Security:** a program that was taken over reaches nothing that does
  not already lie in its own environment.

Speed, convenience and the range of supported hardware play no part in
this phase. They come when the model holds.

## 2 The idea

An ordinary computer has one user account in which every program sees
nearly everything, and nobody can say later how a file got there. The
model sets four thoughts against that.

**A measured boot.** At every start the computer measures the chain from
the state of its firmware to its kernel, compares it with what its owner
declared, and writes a signed report about it. It notices when somebody
has been at it.

**Every task in a machine of its own.** Mail, the browser, the
development environment, an AI assistant: each runs in its own virtual
machine and sees one cut of the data. There is no way from such a machine
to the host. Every machine is made entirely from a description and can be
thrown away and built again the same at any time; what talks to the
network is, where possible, built **transient** and begins every start in
a known state.

**Rings for the data.** The data lies in rings, and the level of
protection rises towards the inside. Outside lies what programs produce
and fetch from the network. Inside lies what the owner **makes their
own**. A file reaches the inner ring only by an explicit **adoption**: a
transaction the owner authorises in person, recorded with checksum,
origin and time in a signed ledger.

**Reports that answer questions.** Every start, of the computer and of an
application, leaves a report; every machine writes its logs to a store it
cannot change itself. So it can be said later which machine ran when and
in which state, where a file came from, and whether it is to be
attributed to the owner. The aim is **plausibility that holds, as far as
possible, before a court**.

## 3 The chain of trust

Every link is checked by the one before it; what each link leaves as
evidence is named beside it.

    hardware (TPM, keys in the owner's token)
      |  measures and checks        evidence: boot report, signed
    boot of the host (elvboot)
      |  starts only the declared   evidence: records, signed commits
    host (minimal, no everyday program)
      |  builds from descriptions   evidence: image with a digest
    image of a guest (immutable)
      |  cloned at every start      evidence: the start in the host's log
    guest (one task, its own address, its own key)
      |  sees only its view         evidence: event store
    outer ring (what the guest produces and fetches)
      |  adoption as a transaction  evidence: ledger, signed
    inner ring (the owner's data)

**The stricter level (a design):** the guest boots measured too, with a
virtual TPM of the host. Then every start of an application is a boot
with a report of its own, and the history of every guest is without
gaps. The report of a guest carries as far as the host that gives it its
TPM; for a third party it is the chain that counts, the report of the
host and under it those of the guests.

## 4 What the model does not do

- **Run time:** a measured boot says in which state something began, not
  what happened afterwards. Against that stand the separation of the
  guests and their being transient.
- **The host is the root:** who rules the host rules everything above it.
  That is why it is small, measured, and carries no everyday program.
- **Law:** what a court makes of the evidence has not been examined. It
  needs a legal assessment before the format of the evidence is fixed.
- **Handling:** everything happens at the command line today.

## 5 What stands today

One computer running FreeBSD, as the object of study. The building
blocks are projects of their own under the BSD 2-clause licence, each
with a test suite.

- **Built and in use:** the measured boot of the host with its report
  ([elvboot](https://github.com/enk-ode/elvboot)); guests, images and
  views from records (vm-bake, on bhyve); the network only through the
  tunnel (vpn-switch, pf); the state of the machine as a daily report
  (sysdiag); encrypted backup (zfreight); an event store that host and
  guests deliver to, each proving itself with its ssh host key; the first
  adoption after the model: commits from a development guest, fetched and
  signed by the owner.
- **Designed, not built:** the rings with ledger and transaction; the
  transient browser guest; checking the digest of an image before every
  start.
- **An idea:** the measured boot in every guest; network card and USB
  taken out of the host into guests of their own.

## 6 For whom

Today for the one who builds it, and for developers who want to study on
a running model how the parts work together. In prospect for professions
that keep the secrets of others and are targets: lawyers, physicians,
journalists, politicians. What counts for them is less the technique of
separation than the documented origin of the data. Until then a legal
assessment is missing, handling without a command line, and an operation
that carries updates and help.

## 7 Related work

Qubes OS (Linux on Xen) has pursued separation by task since 2012 and is
the most mature system of its kind. quBSD models it on FreeBSD with jails
and bhyve, Spectrum OS with one machine per application. This model
differs in the ground it stands on: the measured boot as the first link,
the description as the only source of every machine, and the documented
origin of the data as the aim.
