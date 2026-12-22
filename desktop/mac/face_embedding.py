"""Compute one SFace vector from an in-memory still. No files or network."""
import json
import sys
from pathlib import Path

import cv2
import numpy as np


def encode(image, root):
    if image is None:
        return None
    height, width = image.shape[:2]
    detector = cv2.FaceDetectorYN.create(str(root / 'face_detection_yunet_2023mar.onnx'),
                                         '', (width, height), 0.8)
    _, faces = detector.detect(image)
    if faces is None or len(faces) != 1 or min(faces[0][2:4]) < 90:
        return None
    model = cv2.FaceRecognizerSF.create(str(root / 'face_recognition_sface_2021dec.onnx'), '')
    vector = model.feature(model.alignCrop(image, faces[0])).flatten()
    if vector.size == 128 and np.isfinite(vector).all():
        return vector.tolist()
    return None


if __name__ == '__main__':
    data = sys.stdin.buffer.read(8_388_608)
    image = cv2.imdecode(np.frombuffer(data, np.uint8), cv2.IMREAD_COLOR)
    result = encode(image, Path(sys.argv[1]))
    print(json.dumps(result))
