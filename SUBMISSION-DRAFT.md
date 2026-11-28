# SUBMISSION DRAFT — DoraHacks BUIDL (Aevum Builder Challenge #1)

Draf paket submisi. Semua teks siap tempel; tautan bertanda `[ISI SETELAH …]`
diisi begitu langkah terkait selesai. **Submit dilakukan Kawan sendiri** dari
akun DoraHacks-nya (target 8–9 Des 2026; deadline keras 11 Des 15:00 WIB).
Sebelum submit: cek ulang tab **Rules** di https://dorahacks.io/hackathon/qday
(aturan di sana menang atas semua dokumen lain).

---

## Registrasi (sekali, sebelum submit)

- Hackathon: **Aevum Builder Challenge #1** — https://dorahacks.io/hackathon/qday
- Klik **Register** sebagai solo builder (nama akun: ardrpyap).
- Pastikan profil DoraHacks memuat GitHub yang sama dengan repo publik di bawah.

## Nama proyek

**AgentEscrow Pay**

## Tagline (satu baris)

Trustless escrow payments for AI agents in tUSD8 on Aevum — lock the money,
prove the work on-chain, get paid automatically.

## Track

Native AI Assistants + Confirmation of Payee (gabungan dua track dalam satu
alur pembayaran lengkap).

## Deskripsi (BUIDL description — siap tempel)

Agent marketplaces have a trust deadlock: a payer won't pay an unknown agent
upfront (it might not deliver), and an agent won't deliver first (it might
not get paid). Spending allowances and payroll batches don't solve this —
what a two-sided agent economy needs is the primitive marketplaces have
used for centuries: **escrow with proof of delivery**.

**AgentEscrow Pay** is one complete tUSD8 payment flow on Aevum Testnet:

1. **Confirm the payee.** The payer resolves the agent's name in our
   PayeeRegistry contract and sees the exact address before signing —
   Confirmation of Payee. (QDay's ERC-8004 registry is still in internal
   testing, so, per the starter kit's own instruction, the mapping lives in
   our contract.)
2. **Lock the money — three ways.** Classic approve + transferFrom, a
   one-signature EIP-2612 permit, or a **fully gasless EIP-3009
   authorization** any relayer can submit. Our key design point: the
   EIP-3009 **nonce is a commitment to the exact job terms**
   (`keccak256(payer, payee, amount, deadline, window, specHash)`), so a
   relayer can never redirect a signed authorization to a different job —
   the escrow reverts before funds move if any term is tampered with.
3. **Prove the work.** The agent submits its deliverable; the content hash
   is recorded on-chain as a permanent, verifiable receipt.
4. **Get paid automatically.** Payer confirms, or the dispute window
   lapses. No delivery by the deadline → automatic refund. A dispute
   freezes funds for an arbiter, with a 7-day timeout so money can never
   be trapped forever.

Safety controls are mechanisms, not promises: per-job cap (1,000 tUSD8),
per-payee outstanding cap (5,000 tUSD8), delivery expiry, dispute window +
arbiter + timeout, pause switch, and a full event audit trail. The contracts
are covered by **57 tests** — 50 unit tests plus 7 fork tests that run
against the **real tUSD8** on Aevum Testnet (its own EIP-712 domain,
permit, and EIP-3009 semantics), all passing.

The demo is two headless agent scripts plus a relayer (the on-chain
activity: gasless job creation, delivery, confirmed release, an expiry
refund, and an arbiter-settled dispute — every step citable by tx hash),
and a dependency-free web UI that reads the chain directly: jobs list, job
detail with event timeline, create-job with Confirmation of Payee, and
registry lookup. No login anywhere.

## Tautan (links)

| Field | Nilai |
|---|---|
| GitHub repo (publik) | `[ISI SETELAH PUSH — keputusan akun GitHub Kawan]` |
| Demo (web, tanpa login) | `[ISI SETELAH HOSTING — folder web/ statis]` |
| Explorer — PayeeRegistry | https://explorer-test.qday.info/address/0x695F62A1d673D2f800f2247DC8E8b4a6fa6066fF |
| Explorer — AgentEscrow | https://explorer-test.qday.info/address/0x09301b74E425037CC2AC1bF134612e0fEC2e6dd2 |
| Video demo | (tidak wajib untuk challenge ini; Demo Day top-5 bersifat LIVE 15 Des 13:00 WIB) |

## Bukti on-chain (tempel dari README sesudah deploy + live run)

- PayeeRegistry: `0x695F62A1d673D2f800f2247DC8E8b4a6fa6066fF` — deploy tx `0xc3c661eac64026cf0b5d71d265ca880a56efd7a3c2b92dd0d050fce909c61b2d`
- AgentEscrow: `0x09301b74E425037CC2AC1bF134612e0fEC2e6dd2` — deploy tx `0x8c79be7e2a5441a42276bc781bbc5a0296685cee194ecaa743957981ef76cc5a`
- Deployed from commit: `3fca344`
- Skenario demo (live di Aevum Testnet 28 Nov 2026; log penuh `examples/LIVE-RUN-LOG.txt`):
  - 0a register name `0x3ff8af5acc9781988931ac6dd6ca995670d6f333f81c441b70c9d02c708444f5`
  - A1 gasless create (relayer) `0x90a5d8e0b734b5a64706ba95a4840b576283a9c85943004d060b180bc1d797b8` · A2 deliver `0x5ea5243b8c5370eef8bc956d7f45e6fbdd8a660564b09f877c33583ce4cb9705` · A3 confirm release `0x66bd0e01b37352beea9f3c7fc0d780159f24afe0e4877778770bb361618912d7`
  - B0 approve `0x309d9c67d92fb0a1ffc1975f4e79c022db7a1ee529b7fc1b6f6d4f75344d446a` · B1 fund `0xa81945a965cb7a8362a5b6bf8dd396221216047ae167a2f1f741d99f63e04837` · B3 expiry refund `0xc0f46d36cab2ecd2dce8e5e9fa685a3ee69c8115da63c41eff3f10d87459275a`
  - C1 permit create `0x4d914fde6615adc70b325a96368245e5740edf3acdf6460873e41a64c3c4c303` · C2 deliver `0x5edd1afd5bd07c18c5465ba82916447b7465dba301a24a58b042222a04f818db` · C3 dispute `0x2f2584cf95256534e8f8b45fe5402a072c946518056ed1b5911ede774917f4ec` · C4 arbiter refund `0xdd5192958bd7d559e72d8583f415a9011fbb4dd1399d5ca5b75a8ff176226b01`

## Teknologi

Solidity 0.8.26 (EVM Shanghai, pinned) · Foundry (57 tests) · tUSD8
(EIP-2612 + EIP-3009) · viem (agent scripts) · vanilla JS web demo
(no build step) · Aevum Testnet chain 44005.

## Checklist sebelum klik Submit

- [ ] Tab Rules DoraHacks dicek ulang (otoritas final).
- [ ] Repo publik bisa dibuka dalam browser logged-out; tidak ada
      `.env`/keystore/password di repo maupun riwayat git (`git log -p | grep`).
- [x] Alamat kontrak + commit + tx hash terisi di README dan di draf ini.
- [ ] Demo web hidup tanpa login (uji dari browser bersih / mode samaran HP).
- [ ] Semua anggota tim tercantum (solo: hanya Kawan).
- [ ] Submit sebelum 11 Des 15:00 WIB — target 8–9 Des, portal melambat
      menjelang deadline.
