"""Read an Android TV UIAutomator snapshot after navigating with a D-pad."""
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


def bounds(node):
    return tuple(map(int, re.findall(r'-?\d+', node.attrib['bounds'])))


def check(screen, filename):
    nodes = list(ET.parse(Path(filename)).iter('node'))
    width, height = bounds(nodes[0])[2:]

    def find(name):
        return [n for n in nodes if n.get('resource-id', '').endswith('/' + name)]

    def required(name):
        match = find(name)
        assert len(match) == 1, (screen, name, len(match))
        return match[0]

    def focus_under(parent):
        matches = [n for n in parent.iter('node') if n.get('focused') == 'true']
        assert len(matches) == 1, ('only one list focus', len(matches))
        left, top, right, bottom = bounds(matches[0])
        assert 0 <= left < right <= width
        assert .12 * height <= top < bottom <= .99 * height, (screen, top, bottom)
        return top, bottom

    if screen in ('rail', 'grid', 'shelf'):
        title = required('verba_section')
        assert title.get('text')
        header = [bounds(required(i)) for i in ('verba_section', 'title_orb', 'account_orb',
                                                'verba_studio_orb', 'verba_settings')]
        assert max(p[3] for p in header) < .18 * height
        assert max(p[1]+p[3] for p in header) - min(p[1]+p[3] for p in header) <= .02 * height
        assert all(a[2] < b[0] for a,b in zip(header, header[1:]))
        if screen == 'rail':
            top, bottom = focus_under(required('browse_headers'))
            assert bottom > .60 * height, ('excess blank space', bottom, height)
            assert top > header[0][3]
            assert len(find('header_label')) >= 6
        elif screen == 'grid':
            assert len(find('settings_title')) >= 8
            for icon, name in zip(find('settings_image'), find('settings_title')):
                a, b = bounds(icon), bounds(name)
                assert abs((a[0]+a[2]) - (b[0]+b[2])) <= .01 * width
                assert header[0][3] < a[1] < a[3] <= b[1]
    elif screen in ('panel', 'tail'):
        title = required('decor_title')
        assert title.get('text')
        count = required('verba_position').get('text')
        index, total = map(int, count.split('/'))
        assert 0 < index <= total
        top, bottom = focus_under(required('list'))
        assert top >= bounds(title)[3]
        if screen == 'tail':
            assert index == total and bottom >= .80 * height, (index, total, bottom)
    else:
        raise ValueError(screen)
    print(screen, width, height, 'passed')


if __name__ == '__main__':
    check(*sys.argv[1:])
