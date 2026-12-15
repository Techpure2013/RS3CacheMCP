-- what __PACKAGES_LOADING reads in main and in a module
_G.loadingSeen = { main = __PACKAGES_LOADING }
require("sub")
_G.loadingSeen.after = __PACKAGES_LOADING
