# CLAUDE.md — dns-dnssec-for-operators

"DNS y DNSSEC para Operadores": a hands-on DNSSEC course for small/medium network operators (ISPs, IXPs, small TLDs, universities), covering signing, validation, key management (KASP in BIND) and troubleshooting. All content is written in **Spanish**, so keep new prose in Spanish. The shared build machinery and release process are described in the repo-root `CLAUDE.md`.

## Status

Released (v0.6.4). There are 7 modules (`01-Introduccion` … `07-DNSSEC-Avanzado`) plus `index.md` (preface and syllabus), and each module has a deck. `08-Guia-del-Laboratorio.md` ("El laboratorio") is the part of the lab guide common to every scenario of `../dns-lab/`: logging in, the page, the scenarios, differences from the book, `delv-lab`; it has no deck. Chapters from `09` on are lab scenario guides (`../dns-lab/scenarios/`, milestone M1), one per scenario, with no deck: `09-Lab-Transferencias-TSIG.md` is the `tsig` scenario; `10-Lab-Firma-y-DS.md` (module 4 in the lab, starting where 09 ends) becomes the `signing` scenario in #60; `11-Lab-Hidden-Signer.md` becomes `hidden-signer` in #61, a self-contained scenario from blank nodes through TSIG, signing, the DS and the hidden signer (decided 2026-11-30), so its first part repeats the steps of 09 and 10. The web page renders the common chapter and every scenario's chapter, and fills in each group's `groupNN`/`G`, so those chapters use only those placeholders. Each scenario's `solve.sh` does its chapter's steps, so change the two together, and check with `just test-scenarios` on the lab host. All chapters use neutral Spanish with **tú** ("puedes", "revisa", "fíjate"), never voseo ("podés", "revisá", "fijate"), so they read naturally across Latin America (#34); keep new prose in tú, including deck text. When a module changes, keep its `.md`, its deck script and the PDF in sync.

## Notes

- The v0.6.0–v0.6.4 tags were created before the multi-course layout and are plain `vX.Y.Z`. `EXTRA_TAG_PATTERN := refs/tags/v*` in this course's Makefile keeps them in the title-page version history. New releases are tagged `dns-dnssec-for-operators/vX.Y.Z`.
- `slides/build_module01.py` predates `deck_helpers.py` and inlines its own copies of the helpers. Modules 02–07 import `deck_helpers`.
- Module 7 (NSEC3, the KASP rollover state machine, algorithm rollover, CDS/CDNSKEY, multi-signer) is the densest; its deck has 23 slides.
