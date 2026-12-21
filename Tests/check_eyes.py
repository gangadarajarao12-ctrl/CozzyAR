"""Compare original-size simulator captures to the accepted v0.4 lenses."""
import hashlib
import sys
from pathlib import Path
from PIL import Image

# SHA-256 of the landscape RGB pixel arrays, independent of PNG metadata.
BASELINE = {
    "grid": "6531309f3203c482cb7cff532dbb6f83a2e26aa227ab85baaa1614be32713198",
    "offsets": "7b35ce5d5928c28a3c1f7bfbdead94efcf2e1e7e80513d7f6b42a2241bd7040f",
}


def verify(image, name):
    image = image.convert("RGB")
    if image.height > image.width:
        image = image.transpose(Image.Transpose.ROTATE_90)
    if image.size != (2868, 1320):
        raise ValueError(f"{name} must be the original 2868 x 1320 simulator capture")
    if hashlib.sha256(image.tobytes()).hexdigest() != BASELINE[name]:
        raise ValueError(f"{name} differs from v0.4. Inspect both lenses before releasing.")


if __name__ == "__main__":
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build")
    for name in BASELINE:
        with Image.open(folder / (name + ".png")) as image:
            verify(image, name)
        print("PASS v0.4 RGB pixel match", name)
