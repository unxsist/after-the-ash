# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Reports how visible the wrap-around seam of a tileable texture is (ratio of border jump to the
average neighbour difference). ~1.0 means seamless."""
import sys
import numpy as np
from PIL import Image

for p in sys.argv[1:]:
    a = np.asarray(Image.open(p).convert("RGB"), dtype=np.float32)
    inner_x = np.abs(np.diff(a, axis=1)).mean()
    inner_y = np.abs(np.diff(a, axis=0)).mean()
    seam_x = np.abs(a[:, 0] - a[:, -1]).mean()
    seam_y = np.abs(a[0] - a[-1]).mean()
    print(f"{p}: seam_x {seam_x / inner_x:.2f}  seam_y {seam_y / inner_y:.2f}")
