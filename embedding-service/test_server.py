"""Local tests for the KURE network request and vector compatibility contract."""

import math
import unittest

from server import MODEL_ID, NATIVE_DIMENSIONS, STORAGE_DIMENSIONS, pad_vectors, parse_input


class ContractTests(unittest.TestCase):
    def test_single_and_batched_inputs_keep_order(self):
        self.assertEqual(parse_input({"model": MODEL_ID, "input": "첫돌 지원금"}), ["첫돌 지원금"])
        self.assertEqual(parse_input({"model": MODEL_ID, "dimensions": 1536, "input": ["첫돌", "칠순"]}), ["첫돌", "칠순"])

    def test_wrong_model_dimension_and_invalid_batch_fail(self):
        for body in (
            {"model": "text-embedding-3-large", "input": ["첫돌"]},
            {"model": MODEL_ID, "dimensions": 1024, "input": ["첫돌"]},
            {"model": MODEL_ID, "input": [""]},
            {"model": MODEL_ID, "input": [123]},
            {"model": MODEL_ID, "input": ["첫돌"] * 33},
        ):
            with self.subTest(body=body), self.assertRaises(ValueError):
                parse_input(body)

    def test_padding_preserves_dot_product_and_norm(self):
        native = [[0.6, 0.8] + [0.0] * (NATIVE_DIMENSIONS - 2),
                  [0.8, 0.6] + [0.0] * (NATIVE_DIMENSIONS - 2)]
        rows = pad_vectors(native, 2)
        left, right = [row["embedding"] for row in rows]
        self.assertEqual([row["index"] for row in rows], [0, 1])
        self.assertEqual(len(left), STORAGE_DIMENSIONS)
        self.assertEqual(left[NATIVE_DIMENSIONS:], [0] * (STORAGE_DIMENSIONS - NATIVE_DIMENSIONS))
        self.assertAlmostEqual(math.hypot(*left), 1)
        self.assertAlmostEqual(sum(a * b for a, b in zip(left, right, strict=True)),
                               sum(a * b for a, b in zip(*native, strict=True)))

    def test_invalid_model_output_rejected(self):
        for vector in ([1.0], [0.0] * NATIVE_DIMENSIONS, [float("nan")] * NATIVE_DIMENSIONS):
            with self.subTest(length=len(vector)), self.assertRaises(ValueError):
                pad_vectors([vector], 1)


if __name__ == "__main__":
    unittest.main()
