"""Offline checks for the picker and preflight. No Codex installation needed."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import worker


def model(name, *levels):
    return dict(model=name, supportedReasoningEfforts=[dict(reasoningEffort=v) for v in levels])


class PlanTests(unittest.TestCase):
    models = [model('astra', 'high', 'xhigh', 'max', 'ultra', 'persistent'),
              model('luna', 'high', 'max'), dict(model('hidden', 'high'), hidden=True)]

    def test_limits(self):
        for plan in ('free', 'go', 'plus'):
            self.assertEqual(worker.choices(plan, self.models)['astra'], ['high', 'xhigh', 'max'])
        for plan in ('pro', 'team', 'business', 'enterprise', 'edu'):
            choices = worker.choices(plan, self.models)
            self.assertEqual(choices['astra'], ['high', 'xhigh', 'max', 'ultra'])
            self.assertEqual(choices['luna'], ['high', 'max'])
            self.assertNotIn('hidden', choices)
        for plan in (None, 'unknown'):
            self.assertEqual(worker.choices(plan, self.models)['astra'], ['high'])

    def test_recheck_after_account_change(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(worker, 'account_models') as read:
            job = Path(folder)
            read.return_value = 'pro', self.models
            self.assertIn('ultra', worker.catalog())
            read.return_value = 'plus', self.models
            for setting in ('astra\nultra', 'unknown\nhigh', 'astra\npersistent', 'astra\nbogus'):
                (job / 'settings.txt').write_text(setting)
                with self.assertRaisesRegex(ValueError, 'Unavailable'):
                    worker.model_flags(job)
            (job / 'settings.txt').write_text('astra\nmax')
            self.assertIn('model_reasoning_effort="max"', worker.model_flags(job))
            read.side_effect = OSError()
            with self.assertRaisesRegex(ValueError, 'Cannot check'):
                worker.model_flags(job)


if __name__ == '__main__':
    unittest.main()
