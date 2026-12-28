import type { EvidenceStoragePort } from "@hardness/application/shared";

import { localEvidenceStorage } from "./local.ts";
import { prArtifactStorage } from "./pr-artifact.ts";
import { releaseAssetStorage } from "./release-asset.ts";

export const evidenceStoragePort: EvidenceStoragePort = { prArtifactStorage, releaseAssetStorage, localEvidenceStorage };
