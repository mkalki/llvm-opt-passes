import os
import lit.formats

config.name = "CustomOptPass"
config.test_format = lit.formats.ShTest(execute_external=False)
config.suffixes = [".ll"]
config.test_source_root = os.path.dirname(__file__)
config.test_exec_root = os.path.join(config.test_source_root, "..", "build", "test")

# Override on the command line, e.g.: lit -v test --param plugin=/path/libCustomOptPass.so
params = lit_config.params
root = os.path.abspath(os.path.join(config.test_source_root, ".."))
plugin = params.get("plugin", os.path.join(root, "build", "lib", "libCustomOptPass.so"))
opt = params.get("opt", "opt-18")
filecheck = params.get("filecheck", "FileCheck-18")

# The plugin must be built first; fail loudly instead of running tests without it.
if not os.path.exists(plugin):
    lit_config.fatal("plugin not found: %s (run ninja -C build)" % plugin)

config.substitutions.append(("%opt", opt))
config.substitutions.append(("%FileCheck", filecheck))
config.substitutions.append(("%plugin", plugin))
