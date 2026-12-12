import { describe, expect, it } from '@ohos/hypium';
import { countRuleLines, ruleLineText, RuleEditorLineSource, setRuleLineEnabled } from '../main/ets/data/DnsRuleComposer';

export default function ruleEditorTest() {
  describe('ruleEditor', () => {
    it('keeps original indexes when filtering duplicate rules', 0, () => {
      const rule = '||*.example.org^$important';
      const lines = ['# Group', rule, '', '  ', setRuleLineEnabled(rule, false), '@@||other.org^'];
      const source = new RuleEditorLineSource();
      source.reload(lines.join('\r\n'), 'EXAMPLE');
      expect(source.totalCount()).assertEqual(2);
      expect(source.ruleCount()).assertEqual(3);
      expect(source.commentCount()).assertEqual(1);
      expect(source.disabledCount()).assertEqual(1);
      expect(source.getData(0).disabled).assertEqual(false);
      const item = source.getData(1);
      expect(item.index).assertEqual(4);
      expect(item.disabled).assertEqual(true);
      expect(item.domain).assertEqual('*.example.org');
      expect(item.line).assertEqual(rule);
    });

    it('preserves raw rules and supports all lines disabled', 0, () => {
      const original = '  @@||example.org^$dnstype=AAAA,important  ';
      const off = setRuleLineEnabled(original, false);
      expect(setRuleLineEnabled(off, false)).assertEqual(off);
      expect(ruleLineText(off)).assertEqual(original.trim());
      expect(setRuleLineEnabled(off, true)).assertEqual(original);
      const counts = countRuleLines(['', '# Group', off, '! comment', '  '].join('\n'));
      expect(counts.total).assertEqual(1);
      expect(counts.disabled).assertEqual(1);
    });

    it('moves only the selected original line across filtered duplicate matches', 0, () => {
      const source = new RuleEditorLineSource();
      const rule = '  ||duplicate.org^$important  ';
      const off = setRuleLineEnabled(rule, false);
      const rows = ['# header', rule, '', '@@||other.org^', '# group', off, '! end', ''];
      source.reload(rows.join('\n'), 'DUPLICATE');
      expect(source.edgeIndex(true)).assertEqual(1);
      expect(source.edgeIndex(false)).assertEqual(5);
      const moved = source.moveVisibleRule(1, 0) ?? '';
      expect(moved).assertEqual(['# header', off, rule, '', '@@||other.org^', '# group', '! end', ''].join('\n'));
      source.reload(moved, 'duplicate');
      expect(source.visiblePosition(1)).assertEqual(0);
      expect(source.getData(0).disabled).assertEqual(true);
      expect(source.edgeIndex(false)).assertEqual(4);
      expect(source.moveRule(1, source.edgeIndex(false))).assertEqual(
        ['# header', rule, '', '@@||other.org^', off, '# group', '! end', ''].join('\n'));
    });

    it('honors global edges, clamping drags over headers and footers', 0, () => {
      const source = new RuleEditorLineSource();
      const content = '# header\na.org\nb.org\nc.org\n! end\n';
      source.reload(content);
      expect(source.moveVisibleRule(1, 4)).assertEqual('# header\nb.org\nc.org\na.org\n! end\n');
      expect(source.moveVisibleRule(3, 0)).assertEqual('# header\nc.org\na.org\nb.org\n! end\n');
      source.reload(content, 'b.org');
      expect(source.totalCount()).assertEqual(1);
      expect(source.moveRule(2, source.edgeIndex(true))).assertEqual('# header\nb.org\na.org\nc.org\n! end\n');
      expect(source.moveRule(2, source.edgeIndex(false))).assertEqual('# header\na.org\nc.org\nb.org\n! end\n');
    });

    it('preserves Windows newlines when the final line has no terminator', 0, () => {
      const source = new RuleEditorLineSource();
      source.reload('a.org\r\nb.org\r\nc.org');
      expect(source.moveVisibleRule(2, 0)).assertEqual('c.org\r\na.org\r\nb.org');
      expect(source.moveVisibleRule(0, 2)).assertEqual('b.org\r\nc.org\r\na.org');
    });

    it('rejects invalid drags, comments and moves of the only rule', 0, () => {
      const source = new RuleEditorLineSource();
      source.reload('# header\n\n! hcs:disabled a.org\n! footer');
      expect(source.edgeIndex(true)).assertEqual(2);
      expect(source.edgeIndex(false)).assertEqual(2);
      expect(source.moveVisibleRule(0, 1) === undefined).assertEqual(true);
      expect(source.moveVisibleRule(1, 2) === undefined).assertEqual(true);
      expect(source.moveVisibleRule(-1, 0) === undefined).assertEqual(true);
      expect(source.moveVisibleRule(1, 3) === undefined).assertEqual(true);
      source.reload('# empty');
      expect(source.edgeIndex(true)).assertEqual(-1);
      expect(source.edgeIndex(false)).assertEqual(-1);
    });

    it('never activates comments or blanks', 0, () => {
      for (const text of ['# note', ' ! note', ' ', '! hcs:disabled # comment', '! hcs:disabled ']) {
        expect(setRuleLineEnabled(text, true)).assertEqual(text);
        expect(setRuleLineEnabled(text, false)).assertEqual(text);
        expect(countRuleLines(text).total).assertEqual(0);
      }
    });
  });
}
