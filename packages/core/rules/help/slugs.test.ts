import { describe, expect, it } from "vitest";

import { HELP_GUIDES } from "./catalog.ts";
import { HELP_GUIDE_SLUGS, isHelpGuideSlug } from "./slugs.ts";

describe("the help guide slugs", () => {
  it("are the slugs of the guides in the catalog", () => {
    expect([...HELP_GUIDE_SLUGS].sort()).toEqual(HELP_GUIDES.map((guide) => guide.slug).sort());
  });

  it("accept a guide of the catalog and refuse any other slug", () => {
    expect(isHelpGuideSlug("set-up-september")).toBe(true);
    expect(isHelpGuideSlug("no-such-guide")).toBe(false);
  });
});
