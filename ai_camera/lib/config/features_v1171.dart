/// v11.71 feature switches. Every v11.71 change can be undone by flipping
/// one constant here and rebuilding (no data migration needed).
library;

/// Ultra HD (UHD) tier: the normal HD enhance, then fal SeedVR2 2x
/// (factor ALWAYS 2, noise 0.1, PNG) on the enhance result. Label "Ultra
/// HD" / "UHD", never "4K". Credits = the existing Ultra HD tier
/// ([QualityTier.ultraHd]) — needs Ankush's yes before turning on.
/// Server builds: also env UHD_TIER=1 on the server (FAL_KEY in .env).
/// Key test builds: dart-define FAL_KEY. False → single HD tier (v11.70).
const bool kUhdTier = false;
