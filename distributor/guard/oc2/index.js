// The data guard's entry for opencode 2 (2026-11-24). opencode 2 loads a plugin from a directory (this one: the
// `plugins` entry in ~/.config/opencode/opencode.json points here) and needs a default export {id, setup(ctx)}; the
// v1 export in ../oc_data_guard.js does not run in opencode 2. All the guard's logic stays in ../oc_data_guard.js
// (createHooksV2 wraps the v1 hooks); see the top of that file for what the guard does and why it fails closed.
import { ALLOW_FILE, LOG_FILE, POLICY_FILE, createHooksV2, loadConfig } from '../oc_data_guard.js';

export default {
  id: 'data-guard',
  async setup(ctx) {
    const directory = ctx?.location?.directory ?? process.cwd();
    const h = createHooksV2({
      load: () => loadConfig(POLICY_FILE, [directory]),
      logFile: LOG_FILE,
      allowFile: ALLOW_FILE,
      directory,
    });
    await ctx.tool.hook('execute.before', h.before);
    await ctx.tool.hook('execute.after', h.after);
  },
};
