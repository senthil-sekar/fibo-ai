require "timeout"

seconds = Integer(ARGV.shift, 10)
abort "Timeout must be positive" unless seconds.positive?
pid = Process.spawn(*ARGV, pgroup: true)
begin
  Timeout.timeout(seconds) { Process.wait(pid) }
  exit($?.exitstatus || 2)
rescue Timeout::Error
  warn "Evaluation exceeded its deadline"
  begin
    Process.kill("TERM", -pid)
    Timeout.timeout(5) { Process.wait(pid) }
  rescue Errno::ESRCH, Errno::ECHILD
    # It exited as the deadline fired.
  rescue Timeout::Error
    begin
      Process.kill("KILL", -pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
      # No process remains.
    end
  end
  exit 2
end
