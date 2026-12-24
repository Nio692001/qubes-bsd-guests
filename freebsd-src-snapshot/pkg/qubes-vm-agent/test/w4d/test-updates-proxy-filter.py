#!/usr/bin/env python3
"""No network access. Exercise all shipped proxy copies."""
import array
import asyncio
import os
import runpy
import socket
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

ROOT = Path(__file__).resolve().parents[5]
PROXIES = [ROOT / "openbsd/agent/qubes-vm-agent/files/usr/local/libexec/qubes/qubes-updates-proxy"]
PROXIES += [ROOT / (os + "-src-snapshot/pkg/qubes-vm-agent/flavor/freebsd/opt/qubes/bin/qubes-updates-proxy")
            for os in ("freebsd", "opnsense")]


class Filters(unittest.IsolatedAsyncioTestCase):
    async def test_addresses(self):
        for path in PROXIES:
            proxy = runpy.run_path(str(path))
            loop = asyncio.get_running_loop()
            for addr in ("::ffff:127.0.0.1", "192.0.2.34"):
                with patch.object(loop, "getaddrinfo", AsyncMock(return_value=[(0, 0, 0, "", (addr, 80))])), \
                        patch.dict(proxy["resolve_ok"].__globals__, {"local_addresses": lambda: {"192.0.2.34"}}):
                    with self.assertRaises(PermissionError):
                        await proxy["resolve_ok"]("example", 80)

    async def test_headers(self):
        for path in PROXIES:
            proxy = runpy.run_path(str(path))
            for hp in ("[::1]junk", "x:0", "x:65536", "x:-1", "[::1"):
                with self.assertRaises(ValueError):
                    proxy["split_hostport"](hp, 80)
            for bad in ("X: a\nb", "X: a\rb", "Transfer-Encoding: chunked", "Content-Length: -1",
                        "Content-Length: 3x", "Content-Length: 1\r\nContent-Length: 1"):
                with self.assertRaises(ValueError):
                    proxy["parse_head"](f"GET http://x/ HTTP/1.1\r\n{bad}\r\n\r\n".encode())
            with self.assertRaises(ValueError):
                proxy["parse_head"](b"G@T http://x/ HTTP/1.0\r\n\r\n")

    async def test_worker_handoff(self):
        for path in PROXIES:
            proxy = runpy.run_path(str(path))
            parent, worker = socket.socketpair()
            client, passed = socket.socketpair()
            with parent, worker, client, passed:
                client.setblocking(False)
                broker = asyncio.create_task(proxy["serve"](worker))
                try:
                    socket.send_fds(parent, [b'.'], [passed.fileno()])
                    loop = asyncio.get_running_loop()
                    await loop.sock_sendall(client, b"G@T / HTTP/1.1\r\n\r\n")
                    reply = await asyncio.wait_for(loop.sock_recv(client, 512), 2)
                    self.assertTrue(reply.startswith(b"HTTP/1.0 400"))
                finally:
                    parent.close()
                    await asyncio.wait_for(broker, 2)

    async def test_stream(self):
        for path in PROXIES:
            proxy = runpy.run_path(str(path))
            reader, writer = AsyncMock(), AsyncMock()
            writer.write = list().append
            reader.readexactly.side_effect = lambda n: bytes(n)
            await proxy["stream_body"](reader, writer, 131073)
            self.assertEqual([c.args[0] for c in reader.readexactly.await_args_list], [65536, 65536, 1])

    def test_copies_identical(self):
        contents = [p.read_bytes() for p in PROXIES]
        self.assertEqual(len(contents), 3)
        for data in contents[1:]:
            self.assertEqual(data, contents[0])

    def test_recv_fd_cmsg_space_and_errors(self):
        for path in PROXIES:
            proxy = runpy.run_path(str(path))
            self.assertIn("recv_fd", proxy)
            recv_fd = proxy["recv_fd"]

            parent, worker = socket.socketpair()
            try:
                for k in range(5):
                    r, w = os.pipe()
                    try:
                        os.write(w, f"m{k}".encode())
                    finally:
                        os.close(w)
                    try:
                        socket.send_fds(parent, [b"."], [r])
                    finally:
                        os.close(r)
                for k in range(5):
                    fd = recv_fd(worker)
                    self.assertIsNotNone(fd)
                    try:
                        self.assertFalse(os.get_inheritable(fd))
                        self.assertEqual(os.read(fd, 16), f"m{k}".encode())
                    finally:
                        os.close(fd)
                parent.close()
                self.assertIsNone(recv_fd(worker))
            finally:
                parent.close()
                worker.close()

            class FakeChannel:
                def __init__(self, result):
                    self.result = result
                    self.calls = []

                def recvmsg(self, bufsize, ancbuf=0, flags=0):
                    self.calls.append((bufsize, ancbuf, flags))
                    return self.result

            itemsize = array.array("i").itemsize
            cmsg_space = socket.CMSG_SPACE(itemsize)
            cmsg_len = socket.CMSG_LEN(itemsize)
            expected_flags = getattr(socket, "MSG_CMSG_CLOEXEC", 0)

            empty_chan = FakeChannel((b".", [], 0, None))
            with self.assertRaises(OSError):
                recv_fd(empty_chan)
            self.assertEqual(len(empty_chan.calls), 1)
            bufsize, ancbuf, rflags = empty_chan.calls[0]
            self.assertEqual(bufsize, 1)
            self.assertGreaterEqual(ancbuf, cmsg_space)
            if cmsg_space > cmsg_len:
                self.assertGreater(ancbuf, cmsg_len)
            self.assertEqual(rflags, expected_flags)

            r, w = os.pipe()
            os.close(w)
            ctrunc = getattr(socket, "MSG_CTRUNC", 0) or 1
            anc = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [r]).tobytes())]
            trunc_chan = FakeChannel((b".", anc, ctrunc, None))
            with self.assertRaises(OSError):
                recv_fd(trunc_chan)
            self.assertEqual(trunc_chan.calls, [(1, cmsg_space, expected_flags)])
            with self.assertRaises(OSError):
                os.fstat(r)


if __name__ == "__main__":
    unittest.main()
