#!/usr/bin/env python3
"""Makes the home screen photos in assets/home from assets/wallpapers.

Crops each photo (and its blurred copy) to 16:9 and adds the dark shading that keeps
the text readable, so the TV doesn't have to draw gradients over the whole screen.
Run from the repository root after adding or changing a photo. Needs Pillow and numpy.
"""
import glob
import os

import numpy as np
from PIL import Image

W, H = 1280, 720


def shade(img, strength):
    x = (np.arange(W, dtype=np.float32) + .5) / W
    y = ((np.arange(H, dtype=np.float32) + .5) / H)[:, None]
    # A faint dark cloud behind the text in the middle, and a little at the bottom.
    far = np.sqrt(((x - .5) / .46) ** 2 + ((y - .37) / .52) ** 2)
    cloud = np.interp(far, [0, .5, 1], [.4, .28, 0])
    bottom = np.interp(y, [.6, 1], [0, .4])
    return img * ((1 - cloud * strength) * (1 - bottom * strength))[..., None]


os.makedirs('assets/home', exist_ok=True)
rng = np.random.default_rng(1)
for path in sorted(glob.glob('assets/wallpapers/*.jpg')):
    im = Image.open(path).convert('RGB')
    s = max(W / im.width, H / im.height)
    w, h = W / s, H / s
    im = im.resize((W, H), Image.LANCZOS, box=((im.width - w) / 2, (im.height - h) / 2, (im.width + w) / 2, (im.height + h) / 2))
    blur = path.endswith('_blur.jpg')
    out = shade(np.asarray(im, np.float32), .7 if blur else 1)  # the welcome is lighter
    out += rng.uniform(-.5, .5, out.shape)  # hides steps in the dark parts
    out = Image.fromarray(np.clip(out + .5, 0, 255).astype(np.uint8))
    out.save('assets/home/' + os.path.basename(path), quality=88 if blur else 92, subsampling=0)
