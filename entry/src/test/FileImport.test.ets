import { describe, it, expect } from '@ohos/hypium';
import { hexOf } from '../main/ets/utils/Hex';
import { formatBytes, progressPercent } from '../main/ets/utils/FileSize';

export default function fileImportTest() {
  describe('fileImportHelpers', () => {
    it('hexEncodesBytesLowercase', 0, () => {
      expect(hexOf(new Uint8Array([0, 1, 15, 16, 255]))).assertEqual('00010f10ff');
      expect(hexOf(new Uint8Array(0))).assertEqual('');
    });

    it('formatsByteSizes', 0, () => {
      expect(formatBytes(0)).assertEqual('0 B');
      expect(formatBytes(512)).assertEqual('512 B');
      expect(formatBytes(1024)).assertEqual('1.0 KB');
      expect(formatBytes(1536)).assertEqual('1.5 KB');
      expect(formatBytes(104857600)).assertEqual('100.0 MB');
      expect(formatBytes(-5)).assertEqual('0 B');
    });

    it('computesProgressPercent', 0, () => {
      expect(progressPercent(0, 100)).assertEqual(0);
      expect(progressPercent(50, 100)).assertEqual(50);
      expect(progressPercent(100, 100)).assertEqual(100);
      expect(progressPercent(200, 100)).assertEqual(100);
      expect(progressPercent(5, 0)).assertEqual(0);
      expect(progressPercent(1, 3)).assertEqual(33);
    });
  });
}
