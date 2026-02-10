# Create placeholder mount point and staging
sudo mkdir -p /applications/modules /staging/modules

# Site-wide init: MODULEPATH + site variables
sudo tee /etc/profile.d/10_site_modules.sh >/dev/null <<'EOF'
# All comments are in English
# Default final root and staging root
export SITE_MODULES_ROOT="/applications/modules"
export SITE_STAGING_ROOT="/staging/modules"

# Lmod base module path (Core tree only here; deeper trees are exposed by modulefiles)
module use ${SITE_MODULES_ROOT}/modulefiles/Core

# Convenience: 'ml' short alias exists when lmod package is installed
EOF

# 1. Initial skeleton directory
# Create skeleton in staging
mkdir -p /staging/modules/modulefiles/{Core,CUDA,Compiler,MPI,Apps}
mkdir -p /staging/modules/{software,containers}

# Optional: mirror skeleton for specific versions
mkdir -p /staging/modules/modulefiles/Compiler/gcc/12.2.0
mkdir -p /staging/modules/modulefiles/CUDA/12.4

