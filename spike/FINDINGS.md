# Playback spike findings

## Automated results (YouSee, track 128290519, KBPS_320)
- Login (delegatedlogin GET -> POST 302 -> GET 200) works; tokens extracted.
- `playback.full` returns a **media playlist directly** (no master playlist, no CODECS).
- `#EXT-X-MAP`: **absent** (no fMP4). Segments are `seg-N-a1.ts` = **MPEG-TS** (despite "mp4-320kbps" in the path).
- `#EXT-X-KEY`: **METHOD=AES-128**, relative `URI="encryption.key?Policy=..."`, no IV attribute (IV = media sequence number, MEDIA-SEQUENCE:1). #EXT-X-VERSION:3, VOD, ENDLIST, target 4s.
- Key fetches with plain GET (16 bytes, signed URL, no auth header). Segment 1 raw first16: `a2 39 90 c6 ef 7e de eb c2 b4 ab 50 47 a8 a2 d1` (encrypted).
  Decrypted with the key (AES-128-CBC, IV=seq number): `47 40 00 10 00 00 b0 0d ...` = valid TS (sync 0x47, PAT).
- So it is standard HLS AES-128 (key delivered openly), not Widevine/FairPlay DRM.

## PlayHLS 2.12 comparison
No `EXT-X-KEY`/AES handling anywhere in HLSPLAY/SegmentUtils/ScanHLS/HLSmpeg2/m3u8Utils (grep: only stream-type tables mention AES). It would fetch the encrypted segments and try to parse them as TS.
**Predicted verdict: will NOT play** (ciphertext, no 0x47 sync). Note the MPEG-TS container itself is fine for PlayHLS.

## Options (for the author)
1. Plugin-side transcode/proxy: LMS plugin protocol handler serves a local stream (or uses an ffmpeg rule in custom-convert.conf: ffmpeg handles HLS AES-128 natively) .
2. Contribute AES-128 (and IV rules) support to PlayHLS.
3. Plugin fetches key and rewrites playlist is NOT possible without hosting the decrypted segments; a local proxy decrypting segments (Crypt::CBC / Digest not core; LMS ships Crypt::Rijndael? verify) is an alternative.

## m3u8 URL (for manual test)
Contains a short-lived CloudFront signature (expires ~30 min after generation); not the account token.
```
https://ahls.cdn.247e.com/ahlsaes/assets/mp4-320kbps/02/26/39/d0847fe5-f35a-4882-a0df-da62b5a90e03.mp4/index.m3u8?Policy=eyJTdGF0ZW1lbnQiOiBbeyJSZXNvdXJjZSI6Imh0dHBzOi8vYWhscy5jZG4uMjQ3ZS5jb20vYWhsc2Flcy9hc3NldHMvbXA0LTMyMGticHMvMDIvMjYvMzkvZDA4NDdmZTUtZjM1YS00ODgyLWEwZGYtZGE2MmI1YTkwZTAzLm1wNC8qIiwiQ29uZGl0aW9uIjp7IkRhdGVMZXNzVGhhbiI6eyJBV1M6RXBvY2hUaW1lIjoxNzk2MDQxODk5fX19XX0_&Signature=nQEYI9ssF8HnTnrqyy1-q8OVTWGl-Q~NWQ72fShgCiQsJ5CI3VImtDX8lTbq4juO8Et5SZsOa0Z4Z4MvMtgaehVXMOpwoxQ7kTBpmGv2VE4tm7FXBMrDmIsw9M5G6L49vCAycnZUWuK1d8DMXcCL8wIOZPg7yb1zKs3j4eQdi1ye3Q03DoKk0b8V4AgmTW8i4xG-8c3DclnyhaN1WIhkoKNjQYQdcmP8eQUTF-Ep5QcHEBDd-Kwhm0SR8zBmLD3pnbQAXLVZV4HrtPy~y7F0ZBRfYIl~Cz~CyI~x2TRksi6ZxIkX97OrxMJH8EEv1YJRljp0E8sWfqv1R55W16~imw__&Key-Pair-Id=APKAJY2HPBFJRRPPSOTQ&t=128290519&w=334&u=94629667&p=1458&c=nuumusicapp-web-yousee&pt=st&cat=1796031098&s=OSNC8h5gApPlwiIbxvMVWcq9Vj6Al2AVpt1X9Rt3W1M
```
Rerun `perl spike/fetch_stream.pl` (needs secrets.txt) for a fresh one.

## Manual LMS test: pending
Expected: fails/silence. Record: plays? audible? seek?
