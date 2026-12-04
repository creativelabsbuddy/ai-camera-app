/// v11.71 FINAL credits (Ankush). Mirrors enhance-server/ledger.py, which
/// stays the source of truth (these only drive labels, the offline / test
/// ledger and what the app shows before the server answers).
///
/// Cost per AI photo: HD 1 · library style 1 · custom prompt 2 · Full HD 2 ·
/// Ultra HD 3. Normal camera, Night and Macro stay free. There is no 4K tier.
/// Free: [kSignupCredits] once at signup + 2 free HD a day (entitlements.dart
/// `kFreeDailyCredits`, reset at midnight IST, no rollover).
library;

const int kCostHd = 1;
const int kCostLibraryStyle = 1;
const int kCostCustomPrompt = 2;
const int kCostFullHd = 2;
const int kCostUltraHd = 3;

/// Credits a brand-new account gets once (stored as pack credits).
const int kSignupCredits = 3;
