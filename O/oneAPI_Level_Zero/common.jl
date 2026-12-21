version = v"1.34.0"
api_version = v"1.19.0"

# Collection of sources required to build this package
#
# The level zero repository contains both the API headers and a loader,
# which are versioned independently.
sources = BinaryBuilder.AbstractSource[
    GitSource("https://github.com/oneapi-src/level-zero.git",
              "934714b278f850d164627eeaaa043eee02785a9e"), # tag v1.34.0
]
