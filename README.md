<h1 align="center">Lyra</h1>

<p align="center">
  <strong>Local-first music library manager and pro-grade lossless audio player.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Status-In%20Development-informational" alt="Status: In Development" />
  <a href="#licensing"><img src="https://img.shields.io/badge/License-Proprietary-lightgrey" alt="License: Proprietary" /></a>
</p>

> [!NOTE]
> Lyra is currently in active private development. This repository serves as the public project page and release channel—preview builds will be published under **GitHub Releases** once ready.

---

## Features

- **Four-Layer Music Model (`Work → Track → Audio → Asset`)**: Separates compositions, recordings (originals, covers, remixes), audio masters, and physical files—so every version stays connected and you can switch or compare masters instantly.
- **Pro-Grade Playback & Signal Path**: Configurable resampling engines and quality, Exclusive Mode output, DSD-to-PCM settings, loudness normalization, and end-to-end **Signal Path** inspection.
- **Immutable Storage, Open Data**: Original audio files are never modified and identical copies are deduplicated automatically. All metadata lives in a standard local SQLite database—backup-friendly with zero cloud lock-in.
- **Smart Metadata & Artist Cleanup**: Optional AI-assisted metadata parsing paired with artist alias, merge, and split tools to keep multi-language titles and messy collaborations organized.
- **Cross-Platform & Extensible**: Designed for desktop and mobile with a modular plugin architecture for audio outputs, DSP, and metadata extensions.

---

## Licensing

Lyra is closed-source software currently in pre-release development (**All Rights Reserved**). Your audio files and local SQLite metadata remain completely yours, and the plugin interface is planned to be publicly documented. Final licensing details will be announced ahead of v1.0.

---

## Follow Releases

**Star** or **Watch (Releases only)** this repository to be notified when preview builds drop, or open an [Issue](https://github.com/RyanLin-InfEvo/Lyra/issues) to share feedback.
