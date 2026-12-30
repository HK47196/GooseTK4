import std;
import os;
import gtk4 from "..";
import gtk4_wake from "../gtk4_wake";

struct WakeJob {
    tok: u64,
    val: i64,
}

struct WakeResult {
    answer: i64,
}

thread_fn compute_worker(job: WakeJob) {
    sleep_ms(80);
    qput(WakeResult { answer: job.val * 6 });
    gtk4_wake::signal(job.tok);
}

fn main() {
    let app = gtk4::init();
    defer gtk4::shutdown(app);

    let tok = gtk4::wake_token();
    let start_ns = clock_ns();
    let tid = thread_spawn(compute_worker, WakeJob { tok: tok, val: 7 });

    var ev = default<gtk4::Event>();
    var got_wake = false;
    var result: i64 = 0;

    // 4 s overall timeout catches a broken wakeup; real wakeup must arrive well under 1.5 s.
    var elapsed_ms: i64 = 0;
    while true {
        elapsed_ms = (clock_ns() - start_ns) / 1000000;
        let rem_ms = 4000 - elapsed_ms;
        if rem_ms <= 0 { break; }
        let st = gtk4::poll_event(ev, rem_ms as i32);
        if st == gtk4::POLL_WAKE {
            let res, ok = qpoll<WakeResult>();
            if ok {
                got_wake = true;
                result = res.answer;
                elapsed_ms = (clock_ns() - start_ns) / 1000000;
                break;
            }
        } else if st == gtk4::POLL_QUIT {
            break;
        }
    }

    let waited = thread_wait(tid);
    assert(waited);
    assert(got_wake);
    assert(result == 42);
    assert(elapsed_ms < 1500);
    print("WORKER_WAKE_OK result=", result, " elapsed_ms=", elapsed_ms);
}
