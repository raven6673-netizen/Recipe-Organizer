# Handwritten card OCR gate

Handwritten recipe photos are different from printed recipe scans. A reader can return a plausible sentence while changing a quantity, temperature, duration, or step order. Keep original scans and require a side-by-side review. Do not replace the existing recognizer solely because a candidate reads more words.

## Offline prototype evaluation

Local-only inference was tested on an upright, two-sided handwritten card. Neither the photos nor the extracted text were uploaded or committed. These are desktop prototype results, not Android speed or accuracy claims.

- The [PaddleOCR v5 English mobile model](https://huggingface.co/PaddlePaddle/en_PP-OCRv5_mobile_rec_onnx) read the title and most instructions, but it missed a size and corrupted ingredient fractions.
- The [PaddleOCR v6 small model](https://huggingface.co/PaddlePaddle/PP-OCRv6_small_rec_onnx) paired with the [v6 tiny detector](https://huggingface.co/PaddlePaddle/PP-OCRv6_tiny_det_onnx) was the strongest candidate on that card. It preserved the baking time and numeric temperature, but still lost or altered ingredient quantities. Splitting the ingredient columns and testing contrast variants did not reliably restore the fractions. A high recognition score did not make those quantities correct.
- The tested [quantized TrOCR small conversion](https://huggingface.co/Xenova/trocr-small-handwritten) returned unrelated text on these crops. This result applies to the tested conversion and setup, not every TrOCR configuration.

Do not ship these candidates as automatic handwriting import. Until a reader clears the gate, use **Import transcription** from the scan review, or **Import transcription for these scans** in the editor. This reads a local UTF-8 text file while keeping the original scan attachments. The normal recipe draft review still runs before any fields are applied.

## Acceptance checks for another reader

1. Evaluate unseen cards with stacked fractions, mixed numbers, multiple columns, glare, and two-sided directions. Use synthetic fixtures or explicitly approved public images in CI.
2. Score exact ingredients and amounts, including missing items, and exact temperature, duration, sizes, and order. Equivalence such as `½` and `1/2` is fine; `12` is not. Do not use average text confidence to accept a change to a quantity.
3. Compare against the existing approach on the same photos. Require user review even for the best reader. Check that ambiguous or absent values remain clearly marked rather than silently guessed.
4. Measure installation size, memory, and latency on a physical target Android device in airplane mode before enabling the feature.

## Optional Android handwriting mode

**Try handwritten text (offline)** uses the benchmarked PaddleOCR v6 tiny detector and small recognizer. It is never the default or an automatic import. Before inference the user sees the accuracy and privacy warning. Before copying any draft, the user must review the original pages, check or correct the text, and explicitly confirm. The existing transcription-file import remains available. The model adds about 23 MB of uncompressed assets; weights are verified at build time and bundled in the APK. Only Android 8 or newer can use this optional mode. Standard scans continue to work without it.

For an Android development build, run `python3 packages/recipe_handwriting/prepare_models.py` first. No web services are used to read a card, including on a first scan.
