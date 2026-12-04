import pytest

from wait_for_drop_marker import next_check


@pytest.fixture(autouse=True)
def one_hour_wait(monkeypatch):
    monkeypatch.setenv('DROP_WAIT_HOURS', '1')


def test_wait_polls_every_ten_minutes_until_the_marker_arrives():
    decision = next_check({'marker_found': False}, attempt=1)

    assert decision.should_continue
    assert decision.delay_seconds == 600
    assert not next_check({'marker_found': True}, attempt=2).should_continue


def test_wait_stops_after_drop_wait_hours():
    assert next_check({'marker_found': False}, attempt=6).should_continue
    assert not next_check({'marker_found': False}, attempt=7).should_continue
