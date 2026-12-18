'use strict'
const fs = require('node:fs')
const { replaceOnce } = require('../packaging/desktop.cjs')
function forwardArguments(source) {
  source = replaceOnce(source, 'extern char **environ;', '#include "launch.h"\nextern char **environ;')
  source = replaceOnce(source, 'NSString *resourcePath = [bundle resourcePath];',
    `NSString *resourcePath = [bundle resourcePath];
        if (!paseoAcquireLaunch(resourcePath)) {
            NSLog(@"Mavericks Paseo installation is incomplete or changing.");
            return 1;
        }`)
  const patched = replaceOnce(source,
    'const char *spawnArgv[] = {[nodePath UTF8String], [bootstrapPath UTF8String], NULL};',
    `const char **spawnArgv = calloc((size_t)argc + 3, sizeof(*spawnArgv));
        if (!spawnArgv) return 1;
        spawnArgv[0] = [nodePath UTF8String];
        spawnArgv[1] = [bootstrapPath UTF8String];
        for (int i = 1; i < argc; ++i) spawnArgv[i + 1] = argv[i];`)
  return replaceOnce(patched, 'posix_spawn_file_actions_destroy(&fileActions);',
    'free(spawnArgv);\n        posix_spawn_file_actions_destroy(&fileActions);')
}
if (require.main === module)
  fs.writeFileSync(process.argv[3], forwardArguments(fs.readFileSync(process.argv[2], 'utf8')))
module.exports = { forwardArguments }
