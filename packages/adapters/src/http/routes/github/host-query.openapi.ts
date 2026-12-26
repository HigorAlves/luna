// The `?host=` of a route that names a repository in its path. Apart from the route files, so that they need not import each other.
import { z } from "@hono/zod-openapi";

export const HostQuery = z.object({ host: z.string().optional().openapi({ example: "github.com", description: "github.com when left out; any other is 400 `unsupported_host`" }) });
