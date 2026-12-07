import unittest

from slew import lookup


class Table(unittest.TestCase):
    def test_interpolation_and_extrapolation(self):
        # f(x,y) = x + 2y + xy, with nonuniform axes.
        xs, ys = [0, 1, 3], [0, 2, 5]
        grid = [[x + 2*y + x*y for y in ys] for x in xs]
        for x, y in [(0, 0), (3, 5), (0.5, 1), (2, 4), (20, 0.1), (-1, 9)]:
            self.assertAlmostEqual(lookup(xs, ys, grid, x, y), x + 2*y + x*y)

    def test_bad_axes_or_grid(self):
        for xs, grid in [([0, 0], [[1, 2], [3, 4]]), ([0, 1], [[1, 2]])]:
            with self.assertRaises(ValueError):
                lookup(xs, [0, 1], grid, 0.2, 0.4)


if __name__ == '__main__':
    unittest.main()
